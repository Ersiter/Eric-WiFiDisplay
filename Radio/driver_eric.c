#include "utils/includes.h"
#include <IOKit/IOKitLib.h>
#include "utils/common.h"
#include "utils/eloop.h"
#include "common/ieee802_11_defs.h"
#include "driver.h"
#include "ItlWFD.h"
#include "bridge.h"

typedef struct wfd_packet Packet;
static const u8 bcast[6] = {255, 255, 255, 255, 255, 255};
static const u8 rates[] = {1, 8, 0x8c, 0x12, 0x98, 0x24, 0xb0, 0x48, 0x60, 0x6c};
static struct {
    void *ctx;
    io_connect_t port;
    Packet info, scan, assoc, action;
    u8 owner[6], ssid[32], scan_list[166], ch;
    int ssid_len, scanning, scan_index, state, roc, dwell;
    unsigned int counter;
    struct wpa_scan_results *results;
} r;
static const size_t probe_ie_capacity = sizeof(r.scan.bytes) - (24 + 2 + 32 + sizeof(rates));

static void poll_radio(void *, void *);
static void scan_next(void *, void *);
static void end_listen(void *, void *);
static void start_listen(void *, void *);
static void association_timeout(void *, void *);

static int call(Packet *q, Packet *out) {
    Packet unused;
    q->version = WFD_ABI;
    if (!out)
        out = &unused;
    size_t n = sizeof(*out);
    kern_return_t status = IOConnectCallStructMethod(r.port, 0, q, sizeof(*q), out, &n);
    if (status == kIOReturnBusy)
        return -2;
    return status || n != sizeof(*out) || out->version != WFD_ABI ? -1 : 0;
}

static int freq(int ch) { return ch <= 13 ? 2407 + ch * 5 : 5000 + ch * 5; }
static u8 channel(int f) {
    for (int i = 0; i < r.info.size; ++i)
        if (freq(r.info.bytes[i]) == f)
            return r.info.bytes[i];
    return 0;
}

int shared_freq(void) { return r.info.channel ? freq(r.info.channel) : 0; }
int select_sink(const u8 *peer) {
    Packet p = {.op = WFD_SELECT};
    memcpy(p.addr, peer, 6);
    return call(&p, NULL);
}

static int tune(u8 ch, const u8 *owner) {
    if (!ch)
        return -1;
    if (!owner && r.state && r.ch == ch)
        return 0;
    if (!owner && r.state)
        return -1;
    Packet p = {.op = owner ? WFD_JOIN : WFD_TUNE, .channel = ch};
    if (owner)
        memcpy(p.addr, owner, 6);
    int err = call(&p, NULL);
    if (!err)
        r.ch = ch;
    return err;
}

static void *init(void *ctx, const char *name) {
    r.ctx = ctx;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(WFD_SERVICE));
    if (!s)
        return NULL;
    kern_return_t err = IOServiceOpen(s, mach_task_self(), 0, &r.port);
    IOObjectRelease(s);
    if (err)
        return NULL;
    Packet p = {.op = WFD_OPEN};
    if (call(&p, &r.info) || !r.info.size || r.info.size > 165) {
        if (r.port)
            IOServiceClose(r.port);
        return NULL;
    }
    eloop_register_timeout(0, 1000, poll_radio, NULL, NULL);
    return &r;
}

static void deinit(void *priv) {
    eloop_cancel_timeout(poll_radio, NULL, NULL);
    eloop_cancel_timeout(scan_next, NULL, NULL);
    eloop_cancel_timeout(start_listen, NULL, NULL);
    eloop_cancel_timeout(end_listen, NULL, NULL);
    eloop_cancel_timeout(association_timeout, NULL, NULL);
    if (r.results)
        wpa_scan_results_free(r.results);
    Packet p = {.op = WFD_RELEASE};
    call(&p, NULL);
    if (r.port)
        IOServiceClose(r.port);
    memset(&r, 0, sizeof(r));
}

static int capa(void *priv, struct wpa_driver_capa *c) {
    memset(c, 0, sizeof(*c));
    c->flags = WPA_DRIVER_FLAGS_P2P_DEDICATED_INTERFACE | WPA_DRIVER_FLAGS_P2P_CAPABLE |
               WPA_DRIVER_FLAGS_CONTROL_PORT;
    c->flags2 = WPA_DRIVER_FLAGS2_CONTROL_PORT_RX;
    c->key_mgmt = WPA_DRIVER_CAPA_KEY_MGMT_WPA2_PSK;
    c->enc = WPA_DRIVER_CAPA_ENC_CCMP;
    c->auth = WPA_DRIVER_AUTH_OPEN;
    c->max_scan_ssids = 1;
    c->max_probe_req_ie_len = probe_ie_capacity;
    c->max_remain_on_chan = 2000;
    return 0;
}

static struct hostapd_hw_modes *modes(void *priv, u16 *num, u16 *flags, u8 *dfs, char *country,
                                      size_t country_len) {
    struct hostapd_hw_modes *m = os_calloc(2, sizeof(*m));
    *num = *flags = *dfs = 0;
    if (!m)
        return NULL;
    for (int band = 0; band < 2; ++band) {
        struct hostapd_hw_modes *h = &m[*num];
        h->mode = band ? HOSTAPD_MODE_IEEE80211A : HOSTAPD_MODE_IEEE80211G;
        for (int i = 0; i < r.info.size; ++i)
            if ((r.info.bytes[i] > 14) == band)
                h->num_channels++;
        if (!h->num_channels)
            continue;
        h->channels = os_calloc(h->num_channels, sizeof(*h->channels));
        h->rates = os_calloc(8, sizeof(int));
        if (!h->channels || !h->rates) {
            for (int j = 0; j <= *num; ++j) {
                os_free(m[j].channels);
                os_free(m[j].rates);
            }
            os_free(m);
            *num = 0;
            return NULL;
        }
        h->num_rates = 8;
        for (int i = 0; i < 8; ++i)
            h->rates[i] = (rates[i + 2] & 127) * 5;
        int j = 0;
        for (int i = 0; i < r.info.size; ++i) {
            u8 ch = r.info.bytes[i];
            if ((ch > 14) != band)
                continue;
            h->channels[j].chan = ch;
            h->channels[j++].freq = freq(ch);
        }
        ++*num;
    }
    return m;
}

static const u8 *addr(void *priv) { return r.info.addr; }
static int bssid(void *priv, u8 *a) {
    if (r.state != 3)
        return -1;
    memcpy(a, r.owner, 6);
    return 0;
}
static int ssid(void *priv, u8 *s) {
    if (r.state != 3)
        return -1;
    memcpy(s, r.ssid, r.ssid_len);
    return r.ssid_len;
}

static void header(Packet *p, u8 type, const u8 *dst, const u8 *bss) {
    p->op = WFD_SEND;
    p->channel = r.ch;
    p->bytes[0] = type;
    memcpy(p->bytes + 4, dst, 6);
    memcpy(p->bytes + 10, r.info.addr, 6);
    memcpy(p->bytes + 16, bss, 6);
    p->size = 24;
}
static void append(Packet *p, const void *b, size_t n) {
    if (n)
        memcpy(p->bytes + p->size, b, n);
    p->size += n;
}

static int scan(void *priv, struct wpa_driver_scan_params *p) {
    if (r.scanning || r.state || p->extra_ies_len > probe_ie_capacity)
        return -1;
    const u8 *name = (u8 *)"DIRECT-";
    size_t n = 7;
    if (p->num_ssids && p->ssids[0].ssid_len) {
        n = p->ssids[0].ssid_len;
        name = p->ssids[0].ssid;
        if (n < 7 || n > 32 || memcmp(name, "DIRECT-", 7))
            return -1;
    }
    if (r.results)
        wpa_scan_results_free(r.results);
    r.results = os_zalloc(sizeof(*r.results));
    if (!r.results)
        return -1;
    r.results->res = os_calloc(64, sizeof(*r.results->res));
    if (!r.results->res)
        return -1;
    r.scan = (Packet){0};
    header(&r.scan, 0x40, bcast, bcast);
    u8 tag[2] = {0, (u8)n};
    append(&r.scan, tag, 2);
    append(&r.scan, name, n);
    append(&r.scan, rates, sizeof(rates));
    append(&r.scan, p->extra_ies, p->extra_ies_len);
    int k = 0;
    for (int pass = 0; pass < 3; ++pass) {
        for (int i = 0; i < r.info.size; ++i) {
            u8 ch = r.info.bytes[i];
            int rank = ch == r.info.channel ? 0 : (ch == 1 || ch == 6 || ch == 11) ? 1 : 2;
            if (rank != pass)
                continue;
            if (p->freqs) {
                int *f = p->freqs;
                while (*f && *f != freq(ch))
                    ++f;
                if (!*f)
                    continue;
            }
            r.scan_list[k++] = ch;
        }
    }
    r.scan_list[k] = 0;
    r.scan_index = 0;
    r.scanning = 1;
    eloop_register_timeout(0, 0, scan_next, NULL, NULL);
    return 0;
}

static void scan_next(void *a, void *b) {
    while (r.scan_list[r.scan_index]) {
        u8 ch = r.scan_list[r.scan_index++];
        if (tune(ch, NULL))
            continue;
        r.scan.channel = ch;
        if (!call(&r.scan, NULL)) {
            eloop_register_timeout(0, 60000, scan_next, NULL, NULL);
            return;
        }
    }
    r.scanning = 0;
    os_get_reltime(&r.results->fetch_time);
    wpa_supplicant_event(r.ctx, EVENT_SCAN_RESULTS, NULL);
}
static struct wpa_scan_results *results(void *priv) {
    if (r.scanning)
        return NULL;
    struct wpa_scan_results *s = r.results;
    r.results = NULL;
    return s;
}

static void found(Packet *p) {
    if (!r.scanning || !r.results || p->size <= 36 || r.results->num >= 64)
        return;
    const u8 *b = p->bytes;
    for (size_t i = 0; i < r.results->num; ++i)
        if (!memcmp(r.results->res[i]->bssid, b + 16, 6))
            return;
    struct wpa_scan_res *s = os_zalloc(sizeof(*s) + p->size - 36);
    if (!s)
        return;
    memcpy(s->bssid, b + 16, 6);
    s->freq = freq(p->channel);
    s->beacon_int = WPA_GET_LE16(b + 32);
    s->caps = WPA_GET_LE16(b + 34);
    s->tsf = WPA_GET_LE64(b + 24);
    s->flags = WPA_SCAN_QUAL_INVALID | WPA_SCAN_LEVEL_INVALID | WPA_SCAN_NOISE_INVALID;
    s->ie_len = p->size - 36;
    memcpy(s + 1, b + 36, s->ie_len);
    r.results->res[r.results->num++] = s;
}

static void end_listen(void *a, void *b) {
    if (!r.roc)
        return;
    union wpa_event_data e = {0};
    e.remain_on_channel.freq = r.roc;
    r.roc = 0;
    wpa_supplicant_event(r.ctx, EVENT_CANCEL_REMAIN_ON_CHANNEL, &e);
}
static void start_listen(void *a, void *b) {
    union wpa_event_data e = {0};
    e.remain_on_channel.freq = r.roc;
    e.remain_on_channel.duration = r.dwell;
    eloop_register_timeout(r.dwell / 1000, (r.dwell % 1000) * 1000, end_listen, NULL, NULL);
    wpa_supplicant_event(r.ctx, EVENT_REMAIN_ON_CHANNEL, &e);
}
static int listen_on(void *priv, unsigned f, unsigned ms, const u8 *filter) {
    if (r.roc || tune(channel(f), NULL))
        return -1;
    r.roc = f;
    r.dwell = ms;
    eloop_register_timeout(0, 0, start_listen, NULL, NULL);
    return 0;
}
static int cancel_listen(void *priv) {
    eloop_cancel_timeout(start_listen, NULL, NULL);
    eloop_cancel_timeout(end_listen, NULL, NULL);
    eloop_register_timeout(0, 0, end_listen, NULL, NULL);
    return 0;
}

static int send_action(void *priv, unsigned f, unsigned wait, const u8 *dst, const u8 *src, const u8 *bss,
                       const u8 *data, size_t n, int no_cck, int link) {
    if (!src || !dst || !bss || n > sizeof(r.action.bytes) - 24 || memcmp(src, r.info.addr, 6) ||
        (f && freq(r.ch) != f))
        return -1;
    r.action = (Packet){.token = ++r.counter};
    header(&r.action, 0xd0, dst, bss);
    append(&r.action, data, n);
    return call(&r.action, NULL);
}
static int mlme(void *priv, const u8 *b, size_t n, int noack, unsigned f, const u16 *csa, size_t ncsa,
                int no_encrypt, unsigned wait, int link) {
    Packet p = {.op = WFD_SEND, .channel = r.ch};
    if (n < 24 || n > sizeof(p.bytes) || b[0] != 0x50 || (f && freq(r.ch) != f))
        return -1;
    append(&p, b, n);
    return call(&p, NULL);
}
static int probe_report(void *priv, int report) { return 0; }

static void association_timeout(void *a, void *b) {
    r.state = 0;
    wpa_supplicant_event(r.ctx, EVENT_DISASSOC, NULL);
}
static int associate(void *priv, struct wpa_driver_associate_params *a) {
    if (!a->bssid || !a->ssid || a->ssid_len < 7 || a->ssid_len > 32 || memcmp(a->ssid, "DIRECT-", 7) ||
        a->wpa_ie_len > sizeof(r.assoc.bytes) - 80 || tune(channel(a->freq.freq ?: a->freq_hint), a->bssid))
        return -1;
    memcpy(r.owner, a->bssid, 6);
    memcpy(r.ssid, a->ssid, a->ssid_len);
    r.ssid_len = a->ssid_len;
    r.assoc = (Packet){0};
    header(&r.assoc, 0, r.owner, r.owner);
    u8 fixed[] = {0x11, 0x04, 10, 0, 0, (u8)a->ssid_len};
    append(&r.assoc, fixed, sizeof(fixed));
    append(&r.assoc, a->ssid, a->ssid_len);
    append(&r.assoc, rates, sizeof(rates));
    append(&r.assoc, a->wpa_ie, a->wpa_ie_len);
    Packet p = {0};
    header(&p, 0xb0, r.owner, r.owner);
    append(&p, "\0\0\1\0\0\0", 6);
    if (call(&p, NULL))
        return -1;
    r.state = 1;
    eloop_register_timeout(4, 0, association_timeout, NULL, NULL);
    return 0;
}

static int deauth(void *priv, const u8 *a, u16 reason) {
    eloop_cancel_timeout(association_timeout, NULL, NULL);
    r.state = 0;
    return 0;
}

static int set_key(void *priv, struct wpa_driver_set_key_params *k) {
    // The MLD key table cannot stage an RX-only next key. hostap retries
    // with the final RX/TX install after sending message four.
    if (k->key_flag & KEY_FLAG_NEXT)
        return -1;
    if (k->alg == WPA_ALG_NONE && (r.state != 3 || k->key_idx > 3))
        return 0;
    if (r.state != 3 || k->key_idx < 0 || k->key_idx > 3)
        return -1;
    Packet p = {.op = WFD_KEY, .flags = k->key_idx};
    if (k->alg != WPA_ALG_NONE) {
        if (k->alg != WPA_ALG_CCMP || k->key_len != 16 || k->seq_len > 6)
            return -1;
        memcpy(p.bytes, k->key, 16);
        if (k->seq_len)
            memcpy(p.bytes + 16, k->seq, k->seq_len);
        p.size = 22;
    }
    int err = call(&p, NULL);
    forced_memzero(&p, sizeof(p));
    return err;
}

int send_payload(int proto, const u8 *b, size_t n, int broadcast, int secure) {
    Packet p = {.flags = secure};
    if (r.state != 3 || n > sizeof(p.bytes) - 32)
        return -1;
    header(&p, 8, r.owner, broadcast ? bcast : r.owner);
    append(&p, "\xaa\xaa\x03\0\0\0", 6);
    WPA_PUT_BE16(p.bytes + 30, proto);
    p.size += 2;
    append(&p, b, n);
    return call(&p, NULL);
}

static int eap(void *priv, const u8 *dest, u16 proto, const u8 *b, size_t n, int no_encrypt, int link) {
    if (proto != 0x888e || memcmp(dest, r.owner, 6))
        return -1;
    return send_payload(proto, b, n, 0, !no_encrypt);
}

static void receive(Packet *p) {
    u8 *b = p->bytes;
    size_t n = p->size;
    union wpa_event_data e = {0};
    if (p->op == WFD_ACK) {
        if (!r.action.token || r.action.token != p->token)
            return;
        Packet a = r.action;
        r.action.token = 0;
        e.tx_status.type = WLAN_FC_TYPE_MGMT;
        e.tx_status.stype = WLAN_FC_STYPE_ACTION;
        e.tx_status.dst = a.bytes + 4;
        e.tx_status.data = a.bytes;
        e.tx_status.data_len = a.size;
        e.tx_status.ack = p->flags;
        e.tx_status.link_id = -1;
        wpa_supplicant_event(r.ctx, EVENT_TX_STATUS, &e);
        return;
    }
    if (n < 24 || n > sizeof(p->bytes))
        return;
    if (b[0] == 0x50 || b[0] == 0x80) {
        found(p);
        return;
    }
    if (b[0] == 0xd0 || b[0] == 0x40) {
        e.rx_mgmt.frame = b;
        e.rx_mgmt.frame_len = n;
        e.rx_mgmt.freq = freq(p->channel);
        e.rx_mgmt.link_id = -1;
        wpa_supplicant_event(r.ctx, EVENT_RX_MGMT, &e);
        return;
    }
    if (!r.state || memcmp(b + 10, r.owner, 6) || p->channel != r.ch)
        return;
    if (b[0] == 0xc0 || b[0] == 0xa0) {
        deauth(NULL, NULL, 0);
        wpa_supplicant_event(r.ctx, EVENT_DISASSOC, NULL);
    } else if (r.state == 1 && b[0] == 0xb0 && n >= 30 && !memcmp(b + 24, "\0\0\2\0\0\0", 6)) {
        if (!call(&r.assoc, NULL))
            r.state = 2;
    } else if (r.state == 2 && b[0] == 0x10 && n >= 30 && !WPA_GET_LE16(b + 26)) {
        Packet q = {.op = WFD_ASSOCIATED, .aid = WPA_GET_LE16(b + 28) & 0x3fff};
        if (call(&q, NULL))
            return;
        eloop_cancel_timeout(association_timeout, NULL, NULL);
        r.state = 3;
        e.assoc_info.freq = freq(r.ch);
        e.assoc_info.resp_ies = b + 30;
        e.assoc_info.resp_ies_len = n - 30;
        wpa_supplicant_event(r.ctx, EVENT_ASSOC, &e);
    } else if (r.state == 3 && (b[0] == 8 || b[0] == 0x88)) {
        int secure = b[1] & 0x40;
        size_t h = (b[0] == 8 ? 24 : 26) + (secure ? 8 : 0);
        if (n < h + 8)
            return;
        int type = WPA_GET_BE16(b + h + 6);
        if (type == 0x888e) {
            e.eapol_rx.src = r.owner;
            e.eapol_rx.data = b + h + 8;
            e.eapol_rx.data_len = n - h - 8;
            e.eapol_rx.encrypted = secure ? FRAME_ENCRYPTED : FRAME_NOT_ENCRYPTED;
            e.eapol_rx.link_id = -1;
            wpa_supplicant_event(r.ctx, EVENT_EAPOL_RX, &e);
        } else if (secure)
            bridge_receive(type, b + h + 8, n - h - 8, r.owner);
    }
}

static void poll_radio(void *a, void *b) {
    for (int i = 0; i < 32; ++i) {
        Packet q = {.op = WFD_RECV}, p;
        int result = call(&q, &p);
        if (result == -2)
            break;
        if (result) {
            radio_error();
            return;
        }
        if (!p.op)
            break;
        receive(&p);
    }
    eloop_register_timeout(0, r.state == 3 ? 1500 : 6000, poll_radio, NULL, NULL);
}

const struct wpa_driver_ops wpa_driver_eric_ops = {
    .name = "eric",
    .desc = "Intel Wi-Fi Display client",
    .init = init,
    .deinit = deinit,
    .get_capa = capa,
    .get_hw_feature_data = modes,
    .get_mac_addr = addr,
    .get_bssid = bssid,
    .get_ssid = ssid,
    .scan2 = scan,
    .get_scan_results2 = results,
    .remain_on_channel = listen_on,
    .cancel_remain_on_channel = cancel_listen,
    .send_action = send_action,
    .send_mlme = mlme,
    .probe_req_report = probe_report,
    .associate = associate,
    .deauthenticate = deauth,
    .set_key = set_key,
    .tx_control_port = eap
};
