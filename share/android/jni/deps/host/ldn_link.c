// The link between this app and the other player's app for online play (DM_NET_LAN, local): what the virtual local-wireless network (hle_ldnnet.c) sends to and
// receives from the other app. One UDP socket (IPv6 with IPv4 mapped), a password-authenticated key exchange, then every packet encrypted and authenticated.
//
// Key exchange (CPace on Curve25519, Monocypher): both apps derive the same point G = Elligator2(BLAKE2b("orbitals-cpace-1" | sid | room code)), pick a random
// scalar y and send Y = y·G in a HELLO; the shared secret K = y·Y' (rejected when zero: a low-order point). K and both HELLOs (sorted) give two keys, one per
// direction (BLAKE2b keyed with K). Without the room code a third party learns nothing it can test offline; each wrong guess costs it one online attempt, and
// the attempts are limited (LINK_MAX_TRIES distinct HELLOs, at most one new one a second). HELLOs repeat every 250 ms until the first authenticated packet
// arrives: they also open both NATs (hole punching, when both apps know each other's address).
// Packets: HELLO = "ORH1" | Y (32) | 8 random bytes (who sent it: a restart changes them). DATA = 0xD1 | counter (8, little-endian) | MAC (16) | ciphertext,
// XChaCha20-Poly1305 with the counter as nonce and the tag byte as associated data; a 64-packet replay window. Inside: one message of the virtual network
// (hle_ldnnet.c) or a KEEPALIVE (empty, every second; the link counts as lost after LINK_TIMEOUT_S without any authenticated packet).
// Only authenticated packets from the matched app reach the game; an authenticated packet from a new address moves the link there (a NAT rebinding).
// Rate limit: LINK_MAX_PPS packets a second in, the rest dropped before any work.
//
// Friend mode (DM_NET_FRIEND, instead of a room code): each app has its own X25519 key pair (DM_NET_IDFILE: 32 secret bytes, made by the launcher); its friend code is
// the fingerprint of the public key, SHA-256("orbitals-friend-1" | public key)[0..10] in 16 Crockford base32 characters (XXXX-XXXX-XXXX-XXXX). Both players add each other.
// HELLO = "ORF1" | E (ephemeral, 32) | S (static, 32) | 8 random bytes; a HELLO counts only when S's fingerprint is the friend's. Keys: BLAKE2b over the four
// Diffie-Hellman results ee, ss, e(lo)·S(hi), s(lo)·E(hi) (lo / hi by static key), keyed over both (S, E) pairs: only the holder of the friend's secret key gets them,
// and the ephemeral halves make each session's keys new. The meeting point's key comes from both fingerprints and the day (ldn_rendezvous.c), so only these two find it.
// Settings (environment, set by the launcher):
//   DM_NET_PEER=<address>:<port>  the other app (IPv4 or IPv6 literal; "[v6]:port" or "v4:port"). Without it, the first app that proves the room code is taken.
//   DM_NET_BIND=<port>            this app's UDP port (default: any free port; the launcher shows it for direct connection)
//   DM_NET_CODE=<room code>       the shared secret (default for the loopback tests: "loopback-test")
//   DM_NET_LOOPBACK=1             bind 127.0.0.1 only (two copies on one Mac)
//   DM_NET_FRIEND=<friend code>   friend mode: the other player's friend code (with DM_NET_IDFILE=<this app's secret key file>)
// Tests on one Mac keep the old variables: DM_LDN_PORT=<port> DM_LDN_PEER=127.0.0.1:<port> (implies DM_NET_LOOPBACK=1).
#include "hle.h"
#include "hle_net.h"
#include "../third_party/monocypher/monocypher.h"
#include <pthread.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <unistd.h>
#include <poll.h>
#include <time.h>
#include <fcntl.h>
// SHA-256 for the friend-code fingerprint (Android: no CommonCrypto; a compact public-domain implementation, FIPS 180-4)
static void sha256(const uint8_t *m, size_t n, uint8_t out[32]) {
    static const uint32_t K[64] = {0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,
        0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,
        0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,
        0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,
        0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
    uint32_t h[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    #define ROR(x, r) (((x) >> (r)) | ((x) << (32 - (r))))
    uint64_t bits = (uint64_t)n * 8; size_t total = ((n + 9 + 63) / 64) * 64;
    for (size_t off = 0; off < total; off += 64) {
        uint8_t blk[64]; for (int i = 0; i < 64; i++) { size_t k = off + (size_t)i; blk[i] = k < n ? m[k] : k == n ? 0x80 : 0; }
        if (off + 64 == total) for (int i = 0; i < 8; i++) blk[63 - i] = (uint8_t)(bits >> (8 * i));
        uint32_t w[64]; for (int i = 0; i < 16; i++) w[i] = (uint32_t)blk[4*i] << 24 | (uint32_t)blk[4*i+1] << 16 | (uint32_t)blk[4*i+2] << 8 | blk[4*i+3];
        for (int i = 16; i < 64; i++) { uint32_t s0 = ROR(w[i-15], 7) ^ ROR(w[i-15], 18) ^ (w[i-15] >> 3), s1 = ROR(w[i-2], 17) ^ ROR(w[i-2], 19) ^ (w[i-2] >> 10); w[i] = w[i-16] + s0 + w[i-7] + s1; }
        uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; i++) { uint32_t t1 = hh + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i], t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2; }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
    #undef ROR
    for (int i = 0; i < 8; i++) { out[4*i] = (uint8_t)(h[i] >> 24); out[4*i+1] = (uint8_t)(h[i] >> 16); out[4*i+2] = (uint8_t)(h[i] >> 8); out[4*i+3] = (uint8_t)h[i]; }
}

#define LINK_MAX_TRIES 30
#define LINK_MAX_PPS   20000   // (30 Nov: video over the link, hle_sharelink.c: ~2500 packets a second per 20 Mbit/s)
#define LINK_TIMEOUT_S 15
#define LINK_MTU       2048

static int g_s = -1;
static struct sockaddr_in6 g_peer; static int g_peer_known;   // where packets go (configured, or learnt from an authenticated packet)
static int g_peer_fixed;                                       // DM_NET_PEER given: HELLOs only from that address
static uint8_t g_y[32], g_Y[32], g_tag[8], g_G[32], g_sid[32];
static uint8_t g_ksend[32], g_krecv[32]; static int g_keyed, g_up;   // keyed: a HELLO was answered; up: an authenticated packet arrived
static uint8_t g_peer_Y[32], g_peer_tag[8];
static uint64_t g_send_ctr, g_recv_top, g_recv_win;
static double g_last_auth, g_last_hello_new, g_last_keepalive, g_last_hello_sent;
static int g_tries, g_gave_up, g_loop;
static int is_loopback(const struct sockaddr_in6 *a) { return IN6_IS_ADDR_LOOPBACK(&a->sin6_addr) || (IN6_IS_ADDR_V4MAPPED(&a->sin6_addr) && a->sin6_addr.s6_addr[12] == 127); }
static pthread_mutex_t g_lm = PTHREAD_MUTEX_INITIALIZER;
// friend mode
static int g_friend;                          // DM_NET_FRIEND given
static uint8_t g_fs[32], g_FS[32];            // this app's static key pair
static uint8_t g_ffp[10], g_myfp[10];         // the friend's fingerprint, this app's
static uint8_t g_peer_S[32];
static double g_last_stranger_log;
static const char k_b32[] = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";   // Crockford base32: no I, L, O, U
void dm_friend_fp(const uint8_t S[32], uint8_t fp[10]) {
    uint8_t in[17 + 32], h[32]; memcpy(in, "orbitals-friend-1", 17); memcpy(in + 17, S, 32); sha256(in, sizeof in, h); memcpy(fp, h, 10);
}
void dm_friend_code(const uint8_t fp[10], char out[20]) {   // XXXX-XXXX-XXXX-XXXX
    int k = 0; for (int i = 0; i < 16; i++) {
        int bit = i * 5, v = 0; for (int b = 0; b < 5; b++) { int bb = bit + b; v = v << 1 | (fp[bb >> 3] >> (7 - (bb & 7)) & 1); }
        if (i && !(i % 4)) out[k++] = '-'; out[k++] = k_b32[v];
    }
    out[k] = 0;
}
int dm_friend_parse(const char *s, uint8_t fp[10]) {   // 16 characters, dashes and spaces ignored, I/L read as 1 and O as 0; 1 when well-formed
    memset(fp, 0, 10); int n = 0;
    for (; *s; s++) {
        char c = *s; if (c == '-' || c == ' ') continue;
        if (c >= 'a' && c <= 'z') c = (char)(c - 32);
        if (c == 'I' || c == 'L') c = '1'; else if (c == 'O') c = '0';
        const char *q = strchr(k_b32, c); if (!q || !c || n >= 16) return 0;
        int v = (int)(q - k_b32); for (int b = 0; b < 5; b++) { int bb = n * 5 + b; if (v >> (4 - b) & 1) fp[bb >> 3] |= (uint8_t)(0x80 >> (bb & 7)); }
        n++;
    }
    return n == 16;
}

void dm_ldn_link_recv(const uint8_t *p, size_t n);   // hle_ldnnet.c
int dm_rdv_start(int s, uint16_t port, const char *locator, int quick, const char *build);   // ldn_rendezvous.c
void dm_rdv_packet(const uint8_t *buf, size_t n, const struct sockaddr_in6 *from);
void dm_rdv_tick(int linked);
#define MAX_CAND 48   // (27 Dec, BUG-088: 16; old addresses pushed the new one out)
static struct sockaddr_in6 g_cand[MAX_CAND]; static int g_ncand;   // addresses the meeting point found: HELLOs go to each until one proves the code
void dm_ldn_link_lost(void);
void dm_ldn_link_up(void);

// Choices (local, 30 Nov 2026, android/PLAN_views_launcher.md step 3): after the link is up each app sends its launcher choices, message 0xC1 "v1 full=<0|1>
// share=<0|1> eff=<0|1> ch=<chapter|any> reached=<n>", once a second for 10 s. The game's virtual network starts only when both agree (or 3 s with nothing: an
// older app). Both judge the same way, so a Quick Match pair that is not allowed drops the link on both sides and keeps looking (that address ignored for the run: a restarted app has a new port);
// with a room or friend code the link stays and the difference is logged and shown (dm_link_note)
typedef struct { int got, full, share, eff, reached, two; char ch[40], cp[80]; } caps_t;
static int same_addr(const struct sockaddr_in6 *a, const struct sockaddr_in6 *b);
static void seal_send_fwd(const void *p, size_t n);
static void seal_send(const void *p, size_t n);
static double now_s(void);
static caps_t g_me, g_them;
static int g_verdict = -1;   // -1 not judged, 1 allowed, 0 not (Quick Match: dropped)
static int g_ldn_told; static double g_up_t, g_caps_t;
static char g_note[200];   // a warning for the player (room / friend code: a different chapter, efficiency without a sharing partner)
static struct { struct sockaddr_in6 a; double until; } g_ban[8]; static int g_nban;
static int chapter_index(const char *ch);   // below
static void caps_parse(const char *t, size_t n, caps_t *c) {
    char b[200]; if (n >= sizeof b) n = sizeof b - 1; memcpy(b, t, n); b[n] = 0; memset(c, 0, sizeof *c); c->full = 1;
    for (char *q = strtok(b, " "); q; q = strtok(NULL, " ")) {
        if (!strncmp(q, "full=", 5)) c->full = atoi(q + 5); else if (!strncmp(q, "share=", 6)) c->share = atoi(q + 6);
        else if (!strncmp(q, "eff=", 4)) c->eff = atoi(q + 4); else if (!strncmp(q, "reached=", 8)) c->reached = atoi(q + 8);
        else if (!strncmp(q, "two=", 4)) c->two = atoi(q + 4);   // knows 0xC6 (both directions proven)
        else if (!strncmp(q, "ch=", 3)) strlcpy(c->ch, q + 3, sizeof c->ch);
        else if (!strncmp(q, "cp=", 3)) strlcpy(c->cp, q + 3, sizeof c->cp);
    }
    c->got = 1;
}
static void caps_mine(void) {
    const char *e; g_me.full = !((e = getenv("DM_LITE")) && atoi(e) > 0);
    g_me.share = (e = getenv("DM_NET_ALLOW_SHARE")) && atoi(e) > 0; g_me.eff = (e = getenv("DM_NET_EFFICIENCY")) && atoi(e) > 0; if (g_me.eff) g_me.share = 1;
    if (!(e = getenv("DM_SHARE_ONLINE")) || atoi(e) <= 0) {} else g_me.share = 1;   // an Online GameShare host shares
    g_me.reached = (e = getenv("DM_NET_REACHED")) ? atoi(e) : 0;
    strlcpy(g_me.ch, (e = getenv("DM_NET_CHAPTER")) && *e ? e : "any", sizeof g_me.ch);
    strlcpy(g_me.cp, (e = getenv("DM_NET_CHECKPOINT")) && *e && !strchr(e, ' ') ? e : "-", sizeof g_me.cp);   // the save's HighestCheckpointName (launcher)
}
static void caps_send(void) {   // caller holds g_lm
    char t[160]; int n = snprintf(t + 1, sizeof t - 1, "v1 full=%d share=%d eff=%d ch=%s reached=%d cp=%s", g_me.full, g_me.share, g_me.eff, g_me.ch, g_me.reached, g_me.cp);
    if (n > 0 && (size_t)n + 8 < sizeof t) n += snprintf(t + 1 + n, sizeof t - 1 - (size_t)n, " two=1");
    t[0] = (char)0xC1; seal_send_fwd(t, (size_t)n + 1);
}
// Allowed? 1 yes; 0 no, with why. A lite app needs a sharing partner that draws (not efficiency); efficiency needs a sharing partner; a later chapter needs one who reached it
static int caps_judge(const caps_t *a, const caps_t *b, char *why, size_t wn) {
    for (int k = 0; k < 2; k++) { const caps_t *x = k ? b : a, *y = k ? a : b;
        if (!x->full && !(y->full && y->share && !y->eff)) { snprintf(why, wn, "a lite app needs a partner who allows screen share (and draws both views)"); return 0; }
        if (x->full && x->eff && y->full && !y->share) { snprintf(why, wn, "efficiency mode needs a partner who allows screen share"); return 0; }
    }
    int ca = chapter_index(a->ch), cb = chapter_index(b->ch);
    if (ca >= 0 && cb >= 0 && ca != cb) { snprintf(why, wn, "different starting chapters (%s, %s)", a->ch, b->ch); return 0; }
    int c = ca >= 0 ? ca : cb;
    if (c >= 0 && (!a->full || a->reached <= c) && (!b->full || b->reached <= c)) { snprintf(why, wn, "neither save has reached %s", a->ch[0] && strcmp(a->ch, "any") ? a->ch : b->ch); return 0; }
    return 1;
}
static const char *k_chapters[] = {"SettlementInterior", "FirstArrival", "MusicHulk", "ColourHulk", "GravityHulk", "PumpHulk", "CargoShip", "ShipGraveyard",
                                    "FactoryTrench", "SecretGardens", "TogenBossFight"};   // (the launcher's Chapters.list order)
static int chapter_index(const char *ch) { for (size_t i = 0; i < sizeof k_chapters / sizeof *k_chapters; i++) if (!strcmp(ch, k_chapters[i])) return (int)i; return -1; }
static int banned(const struct sockaddr_in6 *a, double t) { for (int i = 0; i < g_nban; i++) if (g_ban[i].until > t && same_addr(&g_ban[i].a, a) && g_ban[i].a.sin6_port == a->sin6_port) return 1; return 0; }
// (views plan 4) Saves at different points: the player further behind (fewer chapters reached) is warned now and asked at the end of play (the launcher, Launcher.swift
// OnlineSave), through the marker file DM_NET_MISMATCH_FILE; only with "Update save at end of run" on (DM_NET_UPDATE_SAVE=1) and two full games
void dm_front_save_mismatch(void) __attribute__((weak));   // front_mac.m: the warning with its 5 s countdown (B / Esc leaves multiplayer)
static void save_check(void) {   // caller holds g_lm, after an allowed verdict
    const char *u = getenv("DM_NET_UPDATE_SAVE"), *f = getenv("DM_NET_MISMATCH_FILE");
    if (!g_them.full || !g_me.full || !u || atoi(u) <= 0) return;
    if (g_me.reached >= g_them.reached) { if (strcmp(g_me.cp, g_them.cp)) LOG("[net] saves: this save at %s, the other at %s (this one not behind)", g_me.cp, g_them.cp); return; }
    LOG("[net] saves: this save (%s, %d chapters) is behind the other's (%s, %d): warned, asked at the end of play", g_me.cp, g_me.reached, g_them.cp, g_them.reached);
    if (f && *f) { FILE *fp = fopen(f, "w"); if (fp) { fprintf(fp, "%s %d %s %d\n", g_me.cp, g_me.reached, g_them.cp, g_them.reached); fclose(fp); } }
    if (dm_front_save_mismatch) dm_front_save_mismatch();
}
// Leave multiplayer (the warning's B / Esc): the link drops and that app is not met again this run
void dm_link_leave(void) {
    pthread_mutex_lock(&g_lm);
    if (g_up) { if (g_nban < 8) { g_ban[g_nban].a = g_peer; g_ban[g_nban].until = now_s() + 3600; g_nban++; } g_up = 0; g_keyed = 0; g_ncand = 0; g_peer_known = g_peer_fixed; g_gave_up = 1; }
    pthread_mutex_unlock(&g_lm);
    LOG("[net] link: left multiplayer (the player chose to)"); dm_ldn_link_lost();
}
// (views plan 3b) Video at run time, from both apps' choices: this app sends its view when the other is in efficiency mode (or a lite app); it shows the other's
// view when it is in efficiency mode itself and the other shares. An older app (no choices after 3 s): as before (both). Nothing before the link is judged
int dm_link_video_send(void) { pthread_mutex_lock(&g_lm); int r = g_up && (g_them.got ? (!g_them.full || g_them.eff) : g_ldn_told); pthread_mutex_unlock(&g_lm); return r; }
int dm_link_video_recv(void) { pthread_mutex_lock(&g_lm); int r = !g_them.got || (g_me.eff && g_them.full && g_them.share); pthread_mutex_unlock(&g_lm); return r; }
int dm_link_partner_lite(void) { pthread_mutex_lock(&g_lm); int r = g_up && g_them.got && !g_them.full; pthread_mutex_unlock(&g_lm); return r; }   // (a lite app: it plays player 2 here)
int dm_link_note(char *out, size_t n) { pthread_mutex_lock(&g_lm); int r = g_note[0] != 0; if (out && n) strlcpy(out, g_note, n); pthread_mutex_unlock(&g_lm); return r; }
// Who hosts: the app whose save reached the chosen chapter when only one did; else the lower HELLO key. 1 this app, 0 the other, -1 not known
static int host_me(void) {
    if (g_them.got) { int c = chapter_index(strcmp(g_me.ch, "any") ? g_me.ch : g_them.ch);
        if (c >= 0) { int me = g_me.reached > c, th = g_them.full && g_them.reached > c; if (me != th) return me; } }
    return memcmp(g_Y, g_peer_Y, 32) < 0;
}

static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + t.tv_nsec / 1e9; }
static const char *addr_str(const struct sockaddr_in6 *a, char *o, size_t n) {
    char h[INET6_ADDRSTRLEN];
    if (IN6_IS_ADDR_V4MAPPED(&a->sin6_addr)) { inet_ntop(AF_INET, &a->sin6_addr.s6_addr[12], h, sizeof h); snprintf(o, n, "%s:%u", h, ntohs(a->sin6_port)); }
    else { inet_ntop(AF_INET6, &a->sin6_addr, h, sizeof h); snprintf(o, n, "[%s]:%u", h, ntohs(a->sin6_port)); }
    return o;
}
static int same_addr(const struct sockaddr_in6 *a, const struct sockaddr_in6 *b) { return !memcmp(&a->sin6_addr, &b->sin6_addr, 16); }
static int parse_addr(const char *s, struct sockaddr_in6 *o) {   // "1.2.3.4:5", "[::1]:5"; numeric only (no name lookups)
    char h[80]; strlcpy(h, s, sizeof h); char *port, *host = h;
    if (h[0] == '[') { char *e = strchr(h, ']'); if (!e || e[1] != ':') return 0; *e = 0; host = h + 1; port = e + 2; }
    else { port = strrchr(h, ':'); if (!port) return 0; *port++ = 0; }
    memset(o, 0, sizeof *o); o->sin6_family = AF_INET6; o->sin6_port = htons((uint16_t)atoi(port));
    struct in_addr v4;
    if (inet_pton(AF_INET, host, &v4) == 1) { o->sin6_addr.s6_addr[10] = 0xff; o->sin6_addr.s6_addr[11] = 0xff; memcpy(&o->sin6_addr.s6_addr[12], &v4, 4); return 1; }
    return inet_pton(AF_INET6, host, &o->sin6_addr) == 1;
}

// Traffic (local, user 2026-11-29: how much data the two games share): bytes and packets on the wire each way (UDP payload, the 25-byte seal included) and the game's own
// bytes inside them (keep-alives and hellos left out), logged every 10 s while the link is up ("[net] traffic"). Under g_lm, except g_rx_* (the link thread's alone)
// (27 Dec 2026, BUG-088) A silent link looks for a new way: after SEEK_S without a packet this app announces and searches again beside the link and sends sealed packets to every address known; the
// first that is answered moves the link there (the keys stay). The link is kept for SEEK_KEEP_S. As in the hosts' ldn_link.c, without a game to hold
#define SEEK_S 2.5
#define SEEK_KEEP_S 60
#define SEEK_QUICK_S 45   // Quick Match: anybody may say hello, so a silent partner keeps its place this long; a room or friend code proves who it is
static int g_seek; static double g_seek_t, g_seek_tx_t; void dm_rdv_kick(void);
static int quick_match(void) { const char *q = getenv("DM_NET_QUICK"); return q && atoi(q) > 0; }
static uint64_t g_tx_b, g_tx_p, g_tx_game, g_rx_b, g_rx_p, g_rx_game; static double g_traffic_t;
static void send_raw(const void *p, size_t n) { if (g_s >= 0 && g_peer_known) { sendto(g_s, p, n, 0, (const struct sockaddr *)&g_peer, sizeof g_peer); g_tx_b += n; g_tx_p++; } }
// (27 Dec, BUG-088) A changed network can carry packets one way only. 0xC6 <bits>: 1 "I hear you", 2 "I am asking" (a silent link's search; answered at once). The search ends when the partner has said
// that it hears this app (one that knows the message: "two=1" in its choices)
static double g_ask_tx_t; static int g_one_way;
static void hear_send(double t, int asking) { uint8_t m[2] = {0xC6, (uint8_t)((t - g_last_auth < 2 ? 1 : 0) | (asking ? 2 : 0))}; g_ask_tx_t = t; seal_send(m, 2); }   // caller holds g_lm
static void send_hello(void) {
    uint8_t h[76]; size_t hn;
    if (g_friend) { memcpy(h, "ORF1", 4); memcpy(h + 4, g_Y, 32); memcpy(h + 36, g_FS, 32); memcpy(h + 68, g_tag, 8); hn = 76; }
    else { memcpy(h, "ORH1", 4); memcpy(h + 4, g_Y, 32); memcpy(h + 36, g_tag, 8); hn = 44; }
    send_raw(h, hn); g_last_hello_sent = now_s();
    if ((!g_up || g_seek) && g_s >= 0) for (int i = 0; i < g_ncand; i++) if (!g_peer_known || !same_addr(&g_cand[i], &g_peer) || g_cand[i].sin6_port != g_peer.sin6_port)
        sendto(g_s, h, hn, 0, (const struct sockaddr *)&g_cand[i], sizeof g_cand[i]);
}
void dm_link_candidate(const struct sockaddr_in6 *a) {   // the meeting point's thread is the link's own (dm_rdv_packet / dm_rdv_tick run from link_thread)
    pthread_mutex_lock(&g_lm);
    int known = 0; for (int i = 0; i < g_ncand; i++) if (same_addr(&g_cand[i], a) && g_cand[i].sin6_port == a->sin6_port) known = 1;
    if (!known) {   // (27 Dec, BUG-078) a full list lets its oldest address go, as ExoLink for the PC does: with 16 dead ones (this app's own of earlier runs among them) nobody new was ever tried
        static int said; char s[80];
        if (g_ncand == MAX_CAND) { memmove(&g_cand[0], &g_cand[1], sizeof g_cand[0] * (MAX_CAND - 1)); g_ncand--; }
        g_cand[g_ncand++] = *a; if (said < 64) { said++; LOG("[net] meeting point: a possible other player at %s", addr_str(a, s, sizeof s)); }
        if (!g_up) send_hello(); else if (g_seek) g_seek_tx_t = 0;
    }
    pthread_mutex_unlock(&g_lm);
}
static void seal_send(const void *p, size_t n) {   // caller holds g_lm
    if (!g_keyed || n > LINK_MTU) return;
    uint8_t b[25 + LINK_MTU], nonce[24] = {0}; uint64_t c = ++g_send_ctr;
    b[0] = 0xD1; memcpy(b + 1, &c, 8); memcpy(nonce, &c, 8);
    crypto_aead_lock(b + 25, b + 9, g_ksend, nonce, b, 1, p, n);
    send_raw(b, 25 + n);
    if (g_seek && (n == 1 || ((const uint8_t *)p)[0] == 0xC6) && g_s >= 0) for (int i = 0; i < g_ncand; i++) if (!same_addr(&g_cand[i], &g_peer) || g_cand[i].sin6_port != g_peer.sin6_port)
        sendto(g_s, b, 25 + n, 0, (const struct sockaddr *)&g_cand[i], sizeof g_cand[i]);
}
static void seal_send_fwd(const void *p, size_t n) { seal_send(p, n); }
void dm_link_send(const void *p, size_t n) { pthread_mutex_lock(&g_lm);
    if (n && ((const uint8_t *)p)[0] >= 'A' && ((const uint8_t *)p)[0] <= 'Z' && !g_ldn_told) { pthread_mutex_unlock(&g_lm); return; }   // (the game's network waits for both apps' choices)
    seal_send(p, n); if (g_keyed && n <= LINK_MTU) g_tx_game += n; pthread_mutex_unlock(&g_lm); }
int dm_link_up(void) { return g_up; }
// For the Online menu: 0 no link configured, 1 looking for the other player, 2 linked; role (Quick Match: the lower key hosts) 1 host, 2 join, 0 not known yet
int dm_link_state(char *peer, size_t n, int *role) {
    pthread_mutex_lock(&g_lm);
    int st = g_s < 0 ? 0 : g_up ? 2 : 1; if (peer && n) { if (g_up) addr_str(&g_peer, peer, n); else peer[0] = 0; }
    if (role) *role = g_up ? (host_me() ? 1 : 2) : 0;
    pthread_mutex_unlock(&g_lm); return st;
}

static void fresh_key(void) {   // this app's key of the exchange; friend mode: on the standard base point (the CPace point is for room codes)
    arc4random_buf(g_y, 32); if (g_friend) crypto_x25519_public_key(g_Y, g_y); else crypto_x25519(g_Y, g_y, g_G);
}
// (27 Dec, BUG-088) a link given up: a new key too. With the old one a partner that was still searching took this app's HELLO for a repeat and never answered it, and two apps that met again made the
// same session keys with their packet counters back at 0
static void drop_link(void) { g_up = 0; g_keyed = 0; fresh_key(); }   // caller holds g_lm
static void derive(const uint8_t peerY[32]) {   // caller holds g_lm
    uint8_t K[32], zero[32] = {0}; crypto_x25519(K, g_y, peerY);
    if (!crypto_verify32(K, zero)) { LOG("[net] link: a HELLO with a low-order point, ignored"); return; }
    int lo = memcmp(g_Y, peerY, 32) < 0;
    uint8_t tr[96], okm[64]; memcpy(tr, g_sid, 32); memcpy(tr + 32, lo ? g_Y : peerY, 32); memcpy(tr + 64, lo ? peerY : g_Y, 32);
    crypto_blake2b_keyed(okm, 64, K, 32, tr, sizeof tr);
    memcpy(g_ksend, okm + (lo ? 0 : 32), 32); memcpy(g_krecv, okm + (lo ? 32 : 0), 32);
    crypto_wipe(K, 32); crypto_wipe(okm, 64);
    memcpy(g_peer_Y, peerY, 32); g_keyed = 1; g_up = 0; g_send_ctr = 0; g_recv_top = 0; g_recv_win = 0;
}
static void derive_friend(const uint8_t peerE[32], const uint8_t peerS[32]) {   // caller holds g_lm
    uint8_t dh[4][32], zero[32] = {0}; int lo = memcmp(g_FS, peerS, 32) < 0;
    crypto_x25519(dh[0], g_y, peerE); crypto_x25519(dh[1], g_fs, peerS);
    if (lo) { crypto_x25519(dh[2], g_y, peerS); crypto_x25519(dh[3], g_fs, peerE); }   // e(lo)·S(hi), s(lo)·E(hi)
    else    { crypto_x25519(dh[2], g_fs, peerE); crypto_x25519(dh[3], g_y, peerS); }
    for (int i = 0; i < 4; i++) if (!crypto_verify32(dh[i], zero)) { LOG("[net] link: a friend HELLO with a low-order point, ignored"); crypto_wipe(dh, sizeof dh); return; }
    uint8_t K[32], tr[20 + 128], okm[64];
    crypto_blake2b(K, 32, (const uint8_t *)dh, sizeof dh);
    memcpy(tr, "orbitals-friend-kx-1", 20);
    memcpy(tr + 20, lo ? g_FS : peerS, 32); memcpy(tr + 52, lo ? g_Y : peerE, 32); memcpy(tr + 84, lo ? peerS : g_FS, 32); memcpy(tr + 116, lo ? peerE : g_Y, 32);
    crypto_blake2b_keyed(okm, 64, K, 32, tr, sizeof tr);
    memcpy(g_ksend, okm + (lo ? 0 : 32), 32); memcpy(g_krecv, okm + (lo ? 32 : 0), 32);
    crypto_wipe(dh, sizeof dh); crypto_wipe(K, 32); crypto_wipe(okm, 64);
    memcpy(g_peer_Y, peerE, 32); memcpy(g_peer_S, peerS, 32); g_keyed = 1; g_up = 0; g_send_ctr = 0; g_recv_top = 0; g_recv_win = 0;
}
static int replay_ok(uint64_t c) {   // 64-packet window
    if (c > g_recv_top) { uint64_t d = c - g_recv_top; g_recv_win = d >= 64 ? 0 : g_recv_win << d; g_recv_win |= 1; g_recv_top = c; return 1; }
    uint64_t d = g_recv_top - c; if (d >= 64 || (g_recv_win >> d & 1)) return 0;
    g_recv_win |= 1ull << d; return 1;
}

static void *link_thread(void *arg) {
    (void)arg; uint8_t buf[25 + LINK_MTU + 64], pt[LINK_MTU]; double win_t = now_s(); unsigned win_n = 0;
    for (;;) {
        struct pollfd pf = {.fd = g_s, .events = POLLIN}; int r = poll(&pf, 1, 250); double t = now_s();
        dm_rdv_tick(g_up && !g_seek && t - g_last_auth <= SEEK_S);
        pthread_mutex_lock(&g_lm);
        if (!g_up && !g_gave_up && t - g_last_hello_sent > 0.25) send_hello();
        if (g_up && t - g_last_keepalive > 1.0) { uint8_t k = 'K'; seal_send(&k, 1); g_last_keepalive = t; }
        if (g_up && t - g_up_t < 10 && t - g_caps_t >= 1.0) { g_caps_t = t; caps_send(); }
        if (g_up && !g_ldn_told && (g_verdict == 1 || (g_verdict < 0 && !g_them.got && t - g_up_t > 3))) {   // the game's network starts
            g_ldn_told = 1; if (g_verdict < 0) LOG("[net] link: no choices from the other app in 3 s (an older app): playing as before");
            pthread_mutex_unlock(&g_lm); dm_ldn_link_up(); continue;
        }
        if (!g_traffic_t) g_traffic_t = t;
        if (t - g_traffic_t >= 10) { double d = t - g_traffic_t;
            if (g_up) LOG("[net] traffic (%.0f s): out %.1f kB/s in %.0f packets/s (game %.1f kB/s), in %.1f kB/s in %.0f packets/s (game %.1f kB/s); %.2f Mbit/s both ways", d,
                          g_tx_b / d / 1000, g_tx_p / d, g_tx_game / d / 1000, g_rx_b / d / 1000, g_rx_p / d, g_rx_game / d / 1000, (g_tx_b + g_rx_b) * 8 / d / 1e6);
            g_tx_b = g_tx_p = g_tx_game = g_rx_b = g_rx_p = g_rx_game = 0; g_traffic_t = t; }
        if (!g_up) g_seek = 0;
        else if (!g_seek && t - g_last_auth > SEEK_S) { g_seek = 1; g_seek_t = t; g_seek_tx_t = 0; g_one_way = 0; LOG("[net] link: silent for %.1f s: looking for the other player at a new address", t - g_last_auth); dm_rdv_kick(); }
        if (g_seek && t - g_seek_tx_t > 0.5) { g_seek_tx_t = t; uint8_t k = 'K'; seal_send(&k, 1); hear_send(t, 1); if (!quick_match() || t - g_last_auth > SEEK_QUICK_S) send_hello(); }
        if (g_up && (g_seek ? t - g_seek_t + SEEK_S : t - g_last_auth) > SEEK_KEEP_S) {
            drop_link(); g_seek = 0; LOG("[net] link: %s for %d s: lost", g_one_way ? "the other player is heard but does not hear this app" : "no packet from the other player", SEEK_KEEP_S);
            pthread_mutex_unlock(&g_lm); dm_ldn_link_lost(); continue;
        }
        pthread_mutex_unlock(&g_lm);
        if (r <= 0) continue;
        struct sockaddr_in6 from; socklen_t fl = sizeof from;
        ssize_t n = recvfrom(g_s, buf, sizeof buf, MSG_DONTWAIT, (struct sockaddr *)&from, &fl);
        if (n > 0) { g_rx_b += (uint64_t)n; g_rx_p++; }
        if (n <= 0) continue;
        if (t - win_t >= 1.0) { win_t = t; win_n = 0; }
        if (++win_n > LINK_MAX_PPS) continue;   // flood: dropped before any work
        if (from.sin6_family != AF_INET6 || (g_loop && !is_loopback(&from))) continue;
        if (buf[0] == 'd') { dm_rdv_packet(buf, (size_t)n, &from); continue; }   // the meeting point (BitTorrent DHT messages are bencoded dictionaries)
        pthread_mutex_lock(&g_lm);
        if ((n == 76 || n == 44) && banned(&from, t)) { pthread_mutex_unlock(&g_lm); continue; }   // (a Quick Match pair that was not allowed)
        if (g_friend && n == 76 && !memcmp(buf, "ORF1", 4)) {
            if (g_peer_fixed && !same_addr(&from, &g_peer)) { pthread_mutex_unlock(&g_lm); continue; }
            const uint8_t *E = buf + 4, *S = buf + 36, *tag = buf + 68; uint8_t fp[10]; dm_friend_fp(S, fp);
            if (!memcmp(S, g_FS, 32)) {   // our own (a loop), or the same identity on both ends
            } else if (memcmp(fp, g_ffp, 10)) {   // (fingerprints are not secret: a plain compare)
                if (t - g_last_stranger_log > 10) { g_last_stranger_log = t; char a[80]; LOG("[net] link: a HELLO from %s whose friend code is not this friend's: ignored", addr_str(&from, a, sizeof a)); }
            } else if (g_keyed && !memcmp(E, g_peer_Y, 32)) {
                if (!g_up) { if (!g_peer_known) { g_peer = from; g_peer_known = 1; } send_hello(); uint8_t k = 'K'; seal_send(&k, 1); }
            } else if (g_up && t - g_last_auth < 5) {
            } else if (g_gave_up || g_tries >= LINK_MAX_TRIES) {
                if (!g_gave_up) { g_gave_up = 1; LOG("[RED] link: %d friend HELLOs failed: no more attempts (restart online play to try again)", g_tries); }
            } else if (t - g_last_hello_new >= 1.0 || !g_keyed) {
                g_last_hello_new = t; g_tries++;
                derive_friend(E, S); memcpy(g_peer_tag, tag, 8);
                if (!g_peer_fixed) { g_peer = from; g_peer_known = 1; }
                char a[80]; LOG("[net] link: friend HELLO from %s: keys derived, proving the friend's key", addr_str(&from, a, sizeof a));
                send_hello(); uint8_t k = 'K'; seal_send(&k, 1);
            }
            pthread_mutex_unlock(&g_lm); continue;
        }
        if (n == 44 && !memcmp(buf, "ORH1", 4) && !g_friend) {
            if (g_peer_fixed && !same_addr(&from, &g_peer)) { pthread_mutex_unlock(&g_lm); continue; }
            const uint8_t *Y = buf + 4, *tag = buf + 36;
            if (g_keyed && !memcmp(Y, g_peer_Y, 32)) {   // the same HELLO again: the other side has not heard us yet
                if (!g_up) { if (!g_peer_known) { g_peer = from; g_peer_known = 1; } send_hello(); uint8_t k = 'K'; seal_send(&k, 1); }
            } else if (!memcmp(Y, g_Y, 32)) {   // our own (a loop)
            } else if (g_up && t - g_last_auth < (quick_match() ? SEEK_QUICK_S : 5)) {   // a different HELLO while the link is alive: ignored (only a silent link may be replaced)
            } else if (g_gave_up || g_tries >= LINK_MAX_TRIES) {
                if (!g_gave_up) { g_gave_up = 1; LOG("[RED] link: %d different apps failed the room code: no more attempts (restart online play to try again)", g_tries); }
            } else if (t - g_last_hello_new >= 1.0 || !g_keyed) {
                g_last_hello_new = t; g_tries++;
                derive(Y); memcpy(g_peer_tag, tag, 8);
                if (!g_peer_fixed) { g_peer = from; g_peer_known = 1; }
                char a[80]; LOG("[net] link: HELLO from %s: keys derived, proving the room code", addr_str(&from, a, sizeof a));
                send_hello(); uint8_t k = 'K'; seal_send(&k, 1);
            }
            pthread_mutex_unlock(&g_lm); continue;
        }
        if (n >= 26 && buf[0] == 0xD1 && g_keyed && (size_t)n - 25 <= LINK_MTU) {
            uint64_t c; memcpy(&c, buf + 1, 8); uint8_t nonce[24] = {0}; memcpy(nonce, &c, 8); size_t pn = (size_t)n - 25;
            if (crypto_aead_unlock(pt, buf + 9, g_krecv, nonce, buf, 1, buf + 25, pn) || !replay_ok(c)) { pthread_mutex_unlock(&g_lm); continue; }
            int c6 = pn == 2 && pt[0] == 0xC6 ? pt[1] : -1;
            if (g_seek && g_up && g_them.two && !(c6 > 0 && (c6 & 1))) {
                if (!g_one_way) { g_one_way = 1; LOG("[net] link: the other player is heard again after %.1f s; waiting until they hear this app", t - g_seek_t + SEEK_S); g_seek_tx_t = 0; }
            } else if (g_seek && g_up) { LOG("[net] link: the other player answers again after %.1f s%s", t - g_seek_t + SEEK_S, g_them.two ? " (both directions)" : ""); g_seek = 0; }
            g_last_auth = t;
            int came_up = 0;
            if (!g_up) { char a[80]; g_up = 1; g_tries = 0; came_up = 1; const char *q = getenv("DM_NET_QUICK"); int quick = q && atoi(q) > 0;
                         g_up_t = t; g_caps_t = 0; g_them.got = 0; g_verdict = -1; g_ldn_told = 0; g_note[0] = 0;
                         LOG("[net] link: up with %s (%s, packets encrypted)%s", addr_str(&from, a, sizeof a), g_friend ? "the friend's key proven" : quick ? "Quick Match" : "room code proven",
                             quick ? (memcmp(g_Y, g_peer_Y, 32) < 0 ? "; this app hosts" : "; this app joins") : ""); }
            (void)came_up;
            if (!same_addr(&from, &g_peer) || from.sin6_port != g_peer.sin6_port) { char a[80]; g_peer = from; g_peer_known = 1; LOG("[net] link: the other player moved to %s", addr_str(&from, a, sizeof a)); }
            if (c6 >= 0) { if ((c6 & 2) && !g_seek && t - g_ask_tx_t > 0.1) hear_send(t, 0); pthread_mutex_unlock(&g_lm); continue; }
            if (pn >= 2 && pt[0] == 0xC1) {   // the other app's choices
                caps_parse((const char *)pt + 1, pn - 1, &g_them);
                if (g_verdict < 0) {
                    char why[160]; int ok = caps_judge(&g_me, &g_them, why, sizeof why); const char *q = getenv("DM_NET_QUICK"); int quick = q && atoi(q) > 0;
                    LOG("[net] link: the other app: %s, allow screen share %d, efficiency %d, chapter %s (reached %d); %s%s", g_them.full ? "full game" : "lite app", g_them.share, g_them.eff,
                        g_them.ch, g_them.reached, ok ? "allowed" : "not allowed: ", ok ? "" : why);
                    if (!ok && quick) {   // drop, ignore that address for this run, keep looking
                        if (g_nban < 8) { g_ban[g_nban].a = g_peer; g_ban[g_nban].until = t + 3600; g_nban++; }
                        drop_link(); g_peer_known = g_peer_fixed ? 1 : 0; g_ncand = 0; g_verdict = -1;
                        LOG("[net] link: Quick Match pair not allowed: dropped, looking for another player");
                        pthread_mutex_unlock(&g_lm); continue;
                    }
                    if (!ok) { void dm_front_link_note(const char *) __attribute__((weak)); snprintf(g_note, sizeof g_note, "%s", why); if (dm_front_link_note) dm_front_link_note(why);
                               if (g_me.eff && g_them.full && !g_them.share) LOG("[net] link: efficiency mode without a sharing partner: this app draws both views (no video comes: dm_link_video_recv)"); }
                    g_verdict = 1; save_check();
                    if (ok && !g_them.full && g_me.full) { void dm_front_notice(const char *, const char *) __attribute__((weak));   // a lite app: this Mac hosts it in the game's local GameShare
                        LOG("[net] link: the other player uses the lite app: it plays player 2 through the game's local GameShare");
                        if (dm_front_notice) dm_front_notice("Your partner uses the Orbitals Share app", "Choose Play Local, GameShare in the game: they play player 2 and see their view from this Mac."); }
                    LOG("[net] link: %s hosts", host_me() ? "this app" : "the other app");
                }
                pthread_mutex_unlock(&g_lm); continue;
            }
            pthread_mutex_unlock(&g_lm);
            if (pn >= 4 && pt[0] == 0xD5) { void dm_share_link_recv(const uint8_t *, size_t); dm_share_link_recv(pt, pn); continue; }   // Orbitals Share over the link (hle_sharelink.c)
            if (!(pn == 1 && pt[0] == 'K') && g_ldn_told) { g_rx_game += pn; dm_ldn_link_recv(pt, pn); }   // (the game's network: once both apps' choices agree)
            continue;
        }
        pthread_mutex_unlock(&g_lm);   // anything else: dropped
    }
    return NULL;
}

static int loop_peer_only(int loop) { return loop && !getenv("DM_NET_DHT_BOOT"); }   // loopback tests without a meeting point: the peer is given
int dm_link_start(void) {   // once; 1 when a link is running
    static int started; if (started) return g_s >= 0; started = 1;
    const char *lp = getenv("DM_LDN_PORT"), *lpeer = getenv("DM_LDN_PEER");
    const char *bind_p = getenv("DM_NET_BIND"), *peer = getenv("DM_NET_PEER"), *code = getenv("DM_NET_CODE"), *lb = getenv("DM_NET_LOOPBACK");
    int loop = (lb && atoi(lb) > 0) || lp || lpeer;
    if (lp && !bind_p) bind_p = lp;
    if (lpeer && !peer) peer = lpeer;
    { const char *q = getenv("DM_NET_QUICK"); if (!code && q && atoi(q) > 0) code = "quick"; }
    const char *friend = getenv("DM_NET_FRIEND");
    if (friend) {   // friend mode: this app's key from its file, the friend's fingerprint from the code
        const char *idf = getenv("DM_NET_IDFILE"); int fd = idf ? open(idf, O_RDONLY) : -1; ssize_t got = fd >= 0 ? read(fd, g_fs, 32) : -1; if (fd >= 0) close(fd);
        if (got != 32) { LOG("[RED] link: friend mode needs this app's key file (DM_NET_IDFILE): %s", idf ? "not readable" : "not set"); return 0; }
        if (!dm_friend_parse(friend, g_ffp)) { LOG("[RED] link: \"%s\" is not a friend code (16 characters, XXXX-XXXX-XXXX-XXXX)", friend); return 0; }
        crypto_x25519_public_key(g_FS, g_fs); dm_friend_fp(g_FS, g_myfp);
        if (!memcmp(g_myfp, g_ffp, 10)) { LOG("[RED] link: the friend code is this app's own"); return 0; }
        g_friend = 1; code = "friend";
        char me[20], fr[20]; dm_friend_code(g_myfp, me); dm_friend_code(g_ffp, fr); LOG("[net] link: friend mode: this app %s, the friend %s", me, fr);
    }   // Quick Match: a public code, the link encrypted but its peer not authenticated
    if (!code) code = loop ? "loopback-test" : NULL;
    if (!code) { LOG("[RED] link: no room code (DM_NET_CODE): online play needs one"); return 0; }
    g_s = socket(AF_INET6, SOCK_DGRAM, 0); int no = 0; setsockopt(g_s, IPPROTO_IPV6, IPV6_V6ONLY, &no, sizeof no);
    struct sockaddr_in6 a = {.sin6_family = AF_INET6, .sin6_port = htons(bind_p ? (uint16_t)atoi(bind_p) : 0)};
    a.sin6_addr = in6addr_any;   // (a dual-stack socket bound to the mapped 127.0.0.1 receives nothing on macOS: loopback tests drop other sources instead, g_loop)
    g_loop = loop;
    if (g_s < 0 || bind(g_s, (struct sockaddr *)&a, sizeof a)) { LOG("[RED] link: cannot bind UDP port %s (%d)", bind_p ? bind_p : "(any)", errno); if (g_s >= 0) close(g_s); g_s = -1; return 0; }
    socklen_t al = sizeof a; getsockname(g_s, (struct sockaddr *)&a, &al);
    if (peer) { if (parse_addr(peer, &g_peer)) { g_peer_known = g_peer_fixed = 1; } else LOG("[RED] link: the other player's address \"%s\" is not a numeric address:port", peer); }
    if (loop && g_peer_known && !(IN6_IS_ADDR_V4MAPPED(&g_peer.sin6_addr) && g_peer.sin6_addr.s6_addr[12] == 127)) { LOG("[RED] link: loopback tests take loopback peers only"); g_peer_known = g_peer_fixed = 0; }
    // the session: sid from the code's public part (none yet: one room per code), G from sid and the code
    char norm[128]; size_t k = 0; for (const char *c = code; *c && k < sizeof norm - 1; c++) if (*c != ' ' && *c != '-') norm[k++] = (char)((*c >= 'A' && *c <= 'Z') ? *c + 32 : *c); norm[k] = 0;
    crypto_blake2b(g_sid, 32, (const uint8_t *)"orbitals-link-1", 15);
    uint8_t in[32 + 16 + 128], h[32]; memcpy(in, "orbitals-cpace-1", 16); memcpy(in + 16, g_sid, 32); memcpy(in + 48, norm, k);
    crypto_blake2b(h, 32, in, 48 + k); crypto_elligator_map(g_G, h);
    arc4random_buf(g_tag, 8); fresh_key();
    crypto_wipe(in, sizeof in); crypto_wipe(norm, sizeof norm);
    // no address given: the meeting point finds the other app (room code: its first two words are the public locator; Quick Match: DM_NET_QUICK=1)
    const char *quick = getenv("DM_NET_QUICK");
    if (g_friend && !g_peer_known && !loop_peer_only(loop)) {   // the meeting point under both fingerprints (sorted), as hex
        const uint8_t *a1 = memcmp(g_myfp, g_ffp, 10) < 0 ? g_myfp : g_ffp, *a2 = a1 == g_myfp ? g_ffp : g_myfp; char loc[48]; int k2 = 0;
        for (int i = 0; i < 10; i++) k2 += snprintf(loc + k2, sizeof loc - (size_t)k2, "%02x", a1[i]);
        loc[k2++] = '|'; for (int i = 0; i < 10; i++) k2 += snprintf(loc + k2, sizeof loc - (size_t)k2, "%02x", a2[i]);
        dm_rdv_start(g_s, ntohs(a.sin6_port), loc, 2, NULL);
    } else if (!g_peer_known && !loop_peer_only(loop)) {
        char loc[128]; size_t ln = 0; int dashes = 0;
        for (const char *c = code; *c && ln < sizeof loc - 1; c++) { if (*c == '-' || *c == ' ') { if (++dashes == 2) break; loc[ln++] = '-'; } else loc[ln++] = (char)((*c >= 'A' && *c <= 'Z') ? *c + 32 : *c); }
        loc[ln] = 0;
        dm_rdv_start(g_s, ntohs(a.sin6_port), loc, quick && atoi(quick) > 0, getenv("DM_NET_BUILD"));
    }
    char s1[80], s2[80];
    LOG("[net] link: UDP %s%s, other player %s", addr_str(&a, s1, sizeof s1), loop ? " (loopback tests: other sources dropped)" : "", g_peer_known ? addr_str(&g_peer, s2, sizeof s2) : g_friend ? "(the friend, found by the meeting point)" : "(the first app that proves the room code)");
    caps_mine();
    pthread_t t; pthread_create(&t, NULL, link_thread, NULL); pthread_detach(t);
    return 1;
}
