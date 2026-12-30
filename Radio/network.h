#pragma once
#include <sys/ioctl.h>
#include <sys/sockio.h>
#include <sys/kern_control.h>
#include <sys/sys_domain.h>
#include <net/if.h>
#include <net/if_utun.h>
#include <arpa/inet.h>
#include <ifaddrs.h>

static struct {
    u8 mac[6];
    unsigned xid, ip, peer, ticks, lease;
    int tunnel, active;
} net = {.tunnel = -1};

static int private_address(unsigned ip) {
    return (ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8) && (ip & 255) != 255 &&
           (ip & 255) != 0;
}

static int overlaps(void) {
    struct ifaddrs *all;
    if (getifaddrs(&all))
        return 1;
    int conflict = 0;
    for (struct ifaddrs *p = all; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET || !p->ifa_netmask || !(p->ifa_flags & IFF_UP))
            continue;
        unsigned ip = ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
        unsigned mask = ntohl(((struct sockaddr_in *)p->ifa_netmask)->sin_addr.s_addr);
        if (mask && (!((ip ^ net.ip) & mask) || !((ip ^ net.peer) & mask)))
            conflict = 1;
    }
    freeifaddrs(all);
    return conflict;
}

static int valid_ip(const u8 *ip, size_t n, unsigned from, unsigned to) {
    if (n < 20 || n > 1500 || ip[0] != 0x45 || WPA_GET_BE16(ip + 2) != n || (WPA_GET_BE16(ip + 6) & 0x3fff) ||
        WPA_GET_BE32(ip + 12) != from || WPA_GET_BE32(ip + 16) != to)
        return 0;
    return (ip[9] == 6 && n >= 40) || (ip[9] == 17 && n >= 28);
}

static void tunnel_read(int fd, void *a, void *b) {
    u8 buf[1504];
    ssize_t n = read(fd, buf, sizeof(buf));
    if (n <= 0) {
        if (!n || errno != EAGAIN)
            radio_error();
        return;
    }
    if (n > 4 && WPA_GET_BE32(buf) == AF_INET && valid_ip(buf + 4, n - 4, net.ip, net.peer))
        send_payload(0x800, buf + 4, n - 4, 0, 1);
}

static int open_tunnel(void) {
    if (overlaps())
        return -1;
    int fd = socket(PF_SYSTEM, SOCK_DGRAM, SYSPROTO_CONTROL);
    if (fd < 0)
        return -1;
    net.tunnel = fd;
    struct ctl_info info = {0};
    strlcpy(info.ctl_name, UTUN_CONTROL_NAME, sizeof(info.ctl_name));
    if (ioctl(fd, CTLIOCGINFO, &info))
        return -1;
    struct sockaddr_ctl sa = {
        .sc_len = sizeof(sa), .sc_family = AF_SYSTEM, .ss_sysaddr = AF_SYS_CONTROL, .sc_id = info.ctl_id};
    if (connect(fd, (struct sockaddr *)&sa, sizeof(sa)))
        return -1;
    struct ifaliasreq req = {0};
    socklen_t len = sizeof(req.ifra_name);
    if (getsockopt(fd, SYSPROTO_CONTROL, UTUN_OPT_IFNAME, req.ifra_name, &len))
        return -1;
    struct sockaddr_in ip = {.sin_family = AF_INET, .sin_len = sizeof(ip)};
    ip.sin_addr.s_addr = htonl(net.ip);
    memcpy(&req.ifra_addr, &ip, sizeof(ip));
    ip.sin_addr.s_addr = htonl(net.peer);
    memcpy(&req.ifra_broadaddr, &ip, sizeof(ip));
    ip.sin_addr.s_addr = htonl(0xffffffff);
    memcpy(&req.ifra_mask, &ip, sizeof(ip));
    int ctl = socket(AF_INET, SOCK_DGRAM, 0);
    if (ctl < 0)
        return -1;
    struct ifreq flags = {0};
    strlcpy(flags.ifr_name, req.ifra_name, sizeof(flags.ifr_name));
    int result = ioctl(ctl, SIOCAIFADDR, &req);
    if (!result)
        result = ioctl(ctl, SIOCGIFFLAGS, &flags);
    if (!result && !(flags.ifr_flags & IFF_UP)) {
        flags.ifr_flags |= IFF_UP;
        result = ioctl(ctl, SIOCSIFFLAGS, &flags);
    }
    close(ctl);
    if (result || fcntl(fd, F_SETFL, O_NONBLOCK))
        return -1;
    return eloop_register_read_sock(fd, tunnel_read, NULL, NULL);
}

static void dhcp(void) {
    u8 packet[328] = {0x45};
    WPA_PUT_BE16(packet + 2, sizeof(packet));
    packet[8] = 64;
    packet[9] = 17;
    memset(packet + 16, 255, 4);
    unsigned sum = 0;
    for (int i = 0; i < 20; i += 2)
        sum += WPA_GET_BE16(packet + i);
    while (sum >> 16)
        sum = (sum & 65535) + (sum >> 16);
    WPA_PUT_BE16(packet + 10, (u16)~sum);
    WPA_PUT_BE16(packet + 20, 68);
    WPA_PUT_BE16(packet + 22, 67);
    WPA_PUT_BE16(packet + 24, sizeof(packet) - 20);
    u8 *d = packet + 28;
    d[0] = 1;
    d[1] = 1;
    d[2] = 6;
    d[10] = 128;
    WPA_PUT_BE32(d + 4, net.xid);
    memcpy(d + 28, net.mac, 6);
    WPA_PUT_BE32(d + 236, 0x63825363);
    u8 *opt = d + 240;
    *opt++ = 53;
    *opt++ = 1;
    *opt++ = net.ip ? 3 : 1;
    if (net.ip) {
        *opt++ = 50;
        *opt++ = 4;
        WPA_PUT_BE32(opt, net.ip);
        opt += 4;
        *opt++ = 54;
        *opt++ = 4;
        WPA_PUT_BE32(opt, net.peer);
        opt += 4;
    }
    *opt = 255;
    send_payload(0x800, packet, sizeof(packet), 1, 1);
}

static void dhcp_reply(const u8 *ip, size_t n) {
    if (n < 268 || ip[0] != 0x45 || ip[9] != 17 || (WPA_GET_BE16(ip + 6) & 0x3fff) ||
        WPA_GET_BE16(ip + 2) != n || WPA_GET_BE16(ip + 20) != 67 || WPA_GET_BE16(ip + 22) != 68 ||
        WPA_GET_BE16(ip + 24) != n - 20)
        return;
    const u8 *d = ip + 28;
    if (d[0] != 2 || d[1] != 1 || d[2] != 6 || WPA_GET_BE32(d + 4) != net.xid || memcmp(d + 28, net.mac, 6) ||
        WPA_GET_BE32(d + 236) != 0x63825363)
        return;
    unsigned address = WPA_GET_BE32(d + 16), server = 0, lease = 0;
    int type = 0;
    for (size_t i = 268; i < n;) {
        u8 tag = ip[i++];
        if (tag == 255)
            break;
        if (!tag)
            continue;
        if (i == n)
            return;
        unsigned len = ip[i++];
        if (len > n - i)
            return;
        if (tag == 53 && len == 1)
            type = ip[i];
        if (tag == 54 && len == 4)
            server = WPA_GET_BE32(ip + i);
        if (tag == 51 && len == 4)
            lease = WPA_GET_BE32(ip + i);
        i += len;
    }
    if (!private_address(server) || server != WPA_GET_BE32(ip + 12) || !private_address(address) ||
        address == server)
        return;
    if (type == 2 && !net.ip) {
        net.ip = address;
        net.peer = server;
        dhcp();
    } else if (type == 5 && address == net.ip && server == net.peer && lease) {
        if (open_tunnel()) {
            report("ERROR ROUTE\n");
            eloop_terminate();
            return;
        }
        net.ticks = 0;
        net.lease = lease;
        char msg[96], local[INET_ADDRSTRLEN], remote[INET_ADDRSTRLEN];
        struct in_addr src = {htonl(net.ip)}, dst = {htonl(net.peer)};
        inet_ntop(AF_INET, &src, local, sizeof(local));
        inet_ntop(AF_INET, &dst, remote, sizeof(remote));
        snprintf(msg, sizeof(msg), "READY %s %s\n", local, remote);
        report(msg);
    }
}

void bridge_receive(int type, const u8 *p, size_t n, const u8 *owner) {
    if (!net.active)
        return;
    if (net.tunnel < 0) {
        if (type == 0x800)
            dhcp_reply(p, n);
        return;
    }
    if (type == 0x806 && n >= 28 && !memcmp(p, "\0\1\x08\0\6\4\0\1", 8) && !memcmp(p + 8, owner, 6) &&
        WPA_GET_BE32(p + 14) == net.peer && WPA_GET_BE32(p + 24) == net.ip) {
        u8 reply[28];
        memcpy(reply, p, 8);
        reply[7] = 2;
        memcpy(reply + 8, net.mac, 6);
        WPA_PUT_BE32(reply + 14, net.ip);
        memcpy(reply + 18, p + 8, 10);
        send_payload(type, reply, sizeof(reply), 0, 1);
    } else if (type == 0x800 && valid_ip(p, n, net.peer, net.ip) && p[9] == 6 &&
               WPA_GET_BE16(p + 22) == 7236) {
        u8 buf[1504];
        WPA_PUT_BE32(buf, AF_INET);
        memcpy(buf + 4, p, n);
        if (write(net.tunnel, buf, n + 4) < 0 && errno != EAGAIN)
            radio_error();
    }
}

static void network_start(const u8 *mac) {
    memcpy(net.mac, mac, 6);
    net.xid = arc4random();
    net.active = 1;
}

static void network_tick(void) {
    if (net.tunnel < 0 && !(net.ticks % 20))
        dhcp();
    if ((net.tunnel < 0 && net.ticks >= 160) || (net.tunnel >= 0 && net.ticks / 10 >= net.lease)) {
        report("ERROR DHCP\n");
        eloop_terminate();
    }
    ++net.ticks;
}

static void network_stop(void) {
    if (net.tunnel >= 0) {
        eloop_unregister_read_sock(net.tunnel);
        close(net.tunnel);
    }
}
