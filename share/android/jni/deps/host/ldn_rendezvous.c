// The meeting point for online play (DM_NET_LAN, local): how two apps that share a room code find each other's address, with no server of ours.
// The BitTorrent DHT (mainline, BEP 5; dm/third_party/dht, run on the link's own UDP socket, ldn_link.c): each app announces itself under a 20-byte key and asks for the
// others announced under it. The key comes from the room code's public part only (its first two words, the "locator"); the secret part (the last two words) goes only into
// the key exchange (ldn_link.c), so the key reveals nothing a third party could test the code against. Announces use implied_port: the DHT records the address and port
// the announce came from, the NAT's mapping of the link's socket, which the other app then sends its HELLOs to while this app sends to it (hole punching).
//   room code   "kato-mire-subo-lane": locator kato-mire, secret subo-lane; key = BLAKE2b-160("orbitals-room-1" | locator)
//   friend      DM_NET_FRIEND (ldn_link.c): key = BLAKE2b-160("orbitals-friend-1|" | both fingerprints, hex, sorted | "|" | UTC day), today and yesterday
//   Quick Match DM_NET_QUICK=1: key = BLAKE2b-160("orbitals-quick-1" | the game's build | quarter-hour), this quarter and the last; the code is public ("quick"), so the
//               link is encrypted but the other player unauthenticated (anyone also in Quick Match)
// What the DHT sees: this app's address and port, a random node ID (new each run), the key; no name, no version string (dht_init's v is NULL), nothing about the game.
// Bootstrap: DM_NET_DHT_BOOT=<addr:port>[,...] (numeric), else the public routers by name (the only name lookups this app makes: ours, never the game's).
// Tests on one Mac: DM_NET_DHT_BOOT=127.0.0.1:<port> of a local node (dm/tools/dht_node.py) and loopback allowed.
#include "hle.h"
#include "../third_party/monocypher/monocypher.h"
#include <stdio.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <time.h>
#include "../third_party/dht/dht.h"

void dm_link_candidate(const struct sockaddr_in6 *a);   // ldn_link.c
extern int dht_allow_loopback;

static int g_rs = -1, g_on;
#define RDV_KEYS 32
static uint8_t g_key[RDV_KEYS][20]; static int g_nkeys;
static time_t g_next_periodic, g_next_search, g_started;
static time_t g_round_t; static int g_v4_running;   // a search restarted before it finishes never announces (the DHT announces when a search completes): the next waits for it
static uint16_t g_port;

// the DHT's own hooks
int dht_sendto(int s, const void *buf, int len, int flags, const struct sockaddr *to, int tolen) {   // one dual-stack socket: IPv4 as mapped
    (void)s; (void)tolen;
    if (to->sa_family == AF_INET) {
        const struct sockaddr_in *v4 = (const struct sockaddr_in *)to; struct sockaddr_in6 m = {.sin6_family = AF_INET6, .sin6_port = v4->sin_port};
        m.sin6_addr.s6_addr[10] = m.sin6_addr.s6_addr[11] = 0xff; memcpy(&m.sin6_addr.s6_addr[12], &v4->sin_addr, 4);
        return (int)sendto(g_rs, buf, (size_t)len, flags, (struct sockaddr *)&m, sizeof m);
    }
    return (int)sendto(g_rs, buf, (size_t)len, flags, to, sizeof(struct sockaddr_in6));
}
int dht_blacklisted(const struct sockaddr *sa, int salen) { (void)sa; (void)salen; return 0; }
void dht_hash(void *out, int n, const void *a, int na, const void *b, int nb, const void *c, int nc) {
    crypto_blake2b_ctx x; crypto_blake2b_init(&x, (size_t)n); crypto_blake2b_update(&x, a, (size_t)na); crypto_blake2b_update(&x, b, (size_t)nb); crypto_blake2b_update(&x, c, (size_t)nc); crypto_blake2b_final(&x, out);
}
int dht_random_bytes(void *buf, size_t n) { arc4random_buf(buf, n); return (int)n; }

static void found(void *closure, int ev, const unsigned char *ih, const void *data, size_t n) {
    (void)closure; (void)ih;
    if (ev == DHT_EVENT_VALUES) for (size_t i = 0; i + 6 <= n; i += 6) {
        const uint8_t *p = (const uint8_t *)data + i; struct sockaddr_in6 a = {.sin6_family = AF_INET6};
        a.sin6_addr.s6_addr[10] = a.sin6_addr.s6_addr[11] = 0xff; memcpy(&a.sin6_addr.s6_addr[12], p, 4); memcpy(&a.sin6_port, p + 4, 2);
        dm_link_candidate(&a);
    } else if (ev == DHT_EVENT_VALUES6) for (size_t i = 0; i + 18 <= n; i += 18) {
        const uint8_t *p = (const uint8_t *)data + i; struct sockaddr_in6 a = {.sin6_family = AF_INET6};
        memcpy(&a.sin6_addr, p, 16); memcpy(&a.sin6_port, p + 16, 2); dm_link_candidate(&a);
    } else if (ev == DHT_EVENT_SEARCH_DONE || ev == DHT_EVENT_SEARCH_DONE6) {
        if (ev == DHT_EVENT_SEARCH_DONE) { g_v4_running = 0; g_next_search = time(NULL) + 5; }   // announced: look again soon for the other app's announce
        static int logged; if (logged++ < 6) LOG("[net] meeting point: a search round finished (%s)", ev == DHT_EVENT_SEARCH_DONE ? "IPv4" : "IPv6");
    }
}

static void boot(const char *list) {
    char b[512]; strlcpy(b, list, sizeof b); int n = 0;
    for (char *tok = strtok(b, ","); tok; tok = strtok(NULL, ",")) {
        char h[256]; strlcpy(h, tok, sizeof h); char *port = strrchr(h, ':'); if (!port) continue; *port++ = 0;
        char *host = h; if (host[0] == '[') { host++; char *e = strchr(host, ']'); if (e) *e = 0; }
        struct addrinfo hints = {.ai_socktype = SOCK_DGRAM}, *res = NULL;
        if (getaddrinfo(host, port, &hints, &res)) continue;
        for (struct addrinfo *r = res; r; r = r->ai_next) if (r->ai_family == AF_INET || r->ai_family == AF_INET6) { dht_ping_node(r->ai_addr, (int)r->ai_addrlen); n++; }
        freeaddrinfo(res);
    }
    LOG("[net] meeting point: %d bootstrap node(s) asked", n);
}

// Called by ldn_link.c: the socket, its port, and what the room is
int dm_rdv_start(int s, uint16_t port, const char *locator, int quick, const char *build) {
    g_rs = s; g_port = port;
    if (quick == 2) {   // friend: locator = both fingerprints
        time_t d = time(NULL) / 86400;
        for (int k = 0; k < 2; k++) { char in[128]; int n = snprintf(in, sizeof in, "orbitals-friend-1|%s|%lld", locator, (long long)(d - k)); crypto_blake2b(g_key[k], 20, (const uint8_t *)in, (size_t)n); }
        g_nkeys = 2;
    } else if (quick) {   // (30 Nov, phase 4: DM_NET_BUILD may list several tags, ';'-separated, e.g. "gameshare|any;gameshare|ColourHulk": one key per tag and quarter;
        time_t q = time(NULL) / 900;   //  two apps meet when they share a tag: a host offers every chapter its save has reached and "any", a seeker the one it picked)
        const char *b = build ? build : ""; g_nkeys = 0;
        do { const char *e = strchr(b, ';'); size_t tl = e ? (size_t)(e - b) : strlen(b);
            for (int k = 0; k < 2 && g_nkeys < RDV_KEYS; k++) { char in[160]; int n = snprintf(in, sizeof in, "orbitals-quick-1|%.*s|%lld", (int)(tl < 96 ? tl : 96), b, (long long)(q - k));
                crypto_blake2b(g_key[g_nkeys++], 20, (const uint8_t *)in, (size_t)n); }
            b = e ? e + 1 : NULL; } while (b && g_nkeys < RDV_KEYS);
    } else {
        char in[160]; int n = snprintf(in, sizeof in, "orbitals-room-1|%s", locator); crypto_blake2b(g_key[0], 20, (const uint8_t *)in, (size_t)n); g_nkeys = 1;
    }
    const char *bl = getenv("DM_NET_DHT_BOOT");
    if (bl && strstr(bl, "127.0.0.1")) dht_allow_loopback = 1;
    uint8_t id[20]; arc4random_buf(id, sizeof id);
    if (dht_init(s, s, id, NULL) < 0) { LOG("[RED] meeting point: the DHT did not start"); return 0; }
    g_on = 1; g_started = time(NULL);
    boot(bl ? bl : "router.bittorrent.com:6881,dht.transmissionbt.com:6881,router.utorrent.com:6881,dht.libtorrent.org:25401");
    g_next_search = time(NULL) + 3;   // a few seconds for the routing table to fill
    LOG("[net] meeting point: BitTorrent DHT on the link's port %u, %s", port, quick == 2 ? "friend" : quick ? "Quick Match" : "room code");
    return 1;
}
void dm_rdv_packet(const uint8_t *buf, size_t n, const struct sockaddr_in6 *from) {   // a DHT message on the link's socket
    if (!g_on) return;
    time_t sl = 1; uint8_t b[1600]; if (n >= sizeof b) return; memcpy(b, buf, n); b[n] = 0;   // the DHT wants it NUL-terminated
    if (IN6_IS_ADDR_V4MAPPED(&from->sin6_addr)) {
        struct sockaddr_in v4 = {.sin_family = AF_INET, .sin_port = from->sin6_port}; memcpy(&v4.sin_addr, &from->sin6_addr.s6_addr[12], 4);
        dht_periodic(b, n, (struct sockaddr *)&v4, sizeof v4, &sl, found, NULL);
    } else dht_periodic(b, n, (const struct sockaddr *)from, sizeof *from, &sl, found, NULL);
    g_next_periodic = time(NULL) + sl;
}
void dm_rdv_tick(int linked) {   // from the link's loop, about 4 times a second; linked: the other app found, no more searching
    if (!g_on) return;
    time_t t = time(NULL);
    if (t >= g_next_periodic) { time_t sl = 1; dht_periodic(NULL, 0, NULL, 0, &sl, found, NULL); g_next_periodic = t + sl; }
    if (!linked && t >= g_next_search && g_v4_running && t - g_round_t < 120) g_next_search = t + 5;   // (30 Nov: a round still running is not restarted: dht_search resets
    // its nodes' ping counts, so a dead node (3 pings, 10 s apart) never drops out and the round never finishes nor announces: gs2, stale nodes in the meeting point)
    if (!linked && t >= g_next_search) {
        g_round_t = t;
        int good = 0, dub = 0; dht_nodes(AF_INET, &good, &dub, NULL, NULL);
        for (int k = 0; k < g_nkeys; k++) { dht_search(g_key[k], g_port, AF_INET, found, NULL); dht_search(g_key[k], g_port, AF_INET6, found, NULL); }
        static int logged; if (logged++ < 8) LOG("[net] meeting point: announcing and searching (%d good, %d dubious nodes known)", good, dub);
        g_v4_running = 1;
        g_next_search = t + 30;   // or 5 s after this round finishes (found's SEARCH_DONE), whichever comes first
    }
}
