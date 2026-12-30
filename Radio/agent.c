#include <fcntl.h>
#include "utils/includes.h"
#include <sys/un.h>
#include <sys/stat.h>
#include <signal.h>
#include "utils/common.h"
#include "utils/eloop.h"
#include "common/ieee802_11_defs.h"
#include "common/ieee802_11_common.h"
#include "wpa_supplicant_i.h"
#include "ctrl_iface.h"
#include "p2p/p2p.h"
#include "ItlWFD.h"
#include "bridge.h"
static void report(const char *);
#include "network.h"

static int control = -1, connecting, announced, elapsed;
static u8 offered[32][6];
static struct wpa_supplicant *w;

static void report(const char *s) {
    if (write(control, s, strlen(s)) != (ssize_t)strlen(s))
        eloop_terminate();
}

void radio_error(void) {
    report("ERROR RADIO\n");
    eloop_terminate();
}

static int command(const char *text) {
    char buf[192];
    if (strlcpy(buf, text, sizeof(buf)) >= sizeof(buf))
        return -1;
    size_t len = 0;
    char *reply = wpa_supplicant_ctrl_iface_process(w, buf, &len);
    int ok = reply && len >= 2 && !memcmp(reply, "OK", 2);
    os_free(reply);
    return ok ? 0 : -1;
}

static int available(const struct p2p_peer_info *p) {
    if (!p || !p->wfd_subelems || !(p->config_methods & 0x0080))
        return 0;
    const u8 *b = wpabuf_head(p->wfd_subelems);
    size_t n = wpabuf_len(p->wfd_subelems);
    while (n >= 3) {
        size_t len = WPA_GET_BE16(b + 1);
        if (len > n - 3)
            return 0;
        if (!b[0])
            return len == 6 && (b[4] & 0x31) == 0x11;
        n -= 3 + len;
        b += 3 + len;
    }
    return 0;
}

static void choose(int fd, void *a, void *b) {
    u8 i;
    if (read(fd, &i, 1) != 1 || i >= announced || connecting) {
        eloop_terminate();
        return;
    }
    const struct p2p_peer_info *p = p2p_get_peer_info(w->global->p2p, offered[i], 0);
    if (!available(p) || select_sink(offered[i])) {
        radio_error();
        return;
    }
    char cmd[144];
    snprintf(cmd, sizeof(cmd), "P2P_CONNECT " MACSTR " pbc %s", MAC2STR(offered[i]),
             (p->group_capab & P2P_GROUP_CAPAB_GROUP_OWNER) ? "join" : "go_intent=0");
    command("P2P_STOP_FIND");
    if (command(cmd)) {
        report("ERROR PBC\n");
        eloop_terminate();
        return;
    }
    connecting = 1;
    elapsed = 0;
    report("PAIRING\n");
}

static void tick(void *a, void *b) {
    elapsed++;
    if (!connecting) {
        const struct p2p_peer_info *p = NULL;
        while (announced < 32 &&
               (p = p2p_get_peer_info(w->global->p2p, p ? p->p2p_device_addr : NULL, p != NULL))) {
            if (!available(p))
                continue;
            int i = 0;
            while (i < announced && memcmp(offered[i], p->p2p_device_addr, 6))
                ++i;
            if (i != announced)
                continue;
            memcpy(offered[announced++], p->p2p_device_addr, 6);
            char name[sizeof(p->device_name)], line[160];
            strlcpy(name, p->device_name, sizeof(name));
            for (char *s = name; *s; s++)
                if ((unsigned char)*s < 32)
                    *s = ' ';
            snprintf(line, sizeof(line), "PEER %d " MACSTR " %s\n", i, MAC2STR(offered[i]), name);
            report(line);
        }
        if (elapsed >= 600) {
            report("ERROR EXPIRED\n");
            eloop_terminate();
            return;
        }
    } else if (w->wpa_state == WPA_COMPLETED && w->current_ssid && w->key_mgmt == WPA_KEY_MGMT_PSK &&
               w->pairwise_cipher == WPA_CIPHER_CCMP) {
        if (connecting == 1) {
            connecting = 2;
            report("DHCP\n");
            network_start(w->own_addr);
        }
        network_tick();
    } else if (connecting == 2 || elapsed >= 1200) {
        report("ERROR PBC\n");
        eloop_terminate();
        return;
    }
    eloop_register_timeout(0, 100000, tick, NULL, NULL);
}

static int client(const char *path) {
    struct sockaddr_un sa = {.sun_family = AF_UNIX, .sun_len = sizeof(sa)};
    struct stat st;
    if (geteuid() != 0 || strncmp(path, "/tmp/eric-wfd-", 14) ||
        strlcpy(sa.sun_path, path, sizeof(sa.sun_path)) >= sizeof(sa.sun_path) || lstat(path, &st) ||
        !S_ISSOCK(st.st_mode))
        return -1;
    uid_t user;
    gid_t group;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof(sa)) || getpeereid(fd, &user, &group) ||
        user != st.st_uid)
        return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    return fd;
}

int main(int argc, char **argv) {
    if (argc != 2 || (control = client(argv[1])) < 0)
        return 1;
    signal(SIGPIPE, SIG_IGN);
    if (os_program_init())
        return 1;
    struct wpa_params params = {.wpa_debug_level = MSG_ERROR};
    struct wpa_interface iface = {.driver = "eric", .ifname = "wfd0"};
    struct wpa_global *g = wpa_supplicant_init(&params);
    if (!g)
        return 1;
    w = wpa_supplicant_add_iface(g, &iface, NULL);
    int rc = 1;
    if (!w || !g->p2p || command("SET p2p_no_group_iface 1") ||
        command("SET device_name Eric Wi-Fi Display") || command("SET wifi_display 1") ||
        command("WFD_SUBELEM_SET 0 000600101c440032")) {
        report("ERROR INIT\n");
    } else {
        char pref[64];
        u8 op_class, ch;
        if (shared_freq() && ieee80211_freq_to_channel_ext(shared_freq(), 0, CONF_OPER_CHWIDTH_USE_HT,
                                                           &op_class, &ch) != NUM_HOSTAPD_MODES) {
            snprintf(pref, sizeof(pref), "SET p2p_pref_chan %u:%u", op_class, ch);
            command(pref);
        }
        if (command("P2P_FIND 60"))
            report("ERROR FIND\n");
        else {
            report("FIND\n");
            if (eloop_register_read_sock(control, choose, NULL, NULL)) {
                report("ERROR INIT\n");
                wpa_supplicant_deinit(g);
                os_program_deinit();
                return 1;
            }
            eloop_register_timeout(0, 100000, tick, NULL, NULL);
            rc = wpa_supplicant_run(g);
            eloop_cancel_timeout(tick, NULL, NULL);
            eloop_unregister_read_sock(control);
        }
    }
    network_stop();
    wpa_supplicant_deinit(g);
    os_program_deinit();
    return rc != 0;
}
