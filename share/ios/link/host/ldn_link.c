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
#include "dm_input.h"
#include "ldn_pause.h"
#include "../third_party/monocypher/monocypher.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <unistd.h>
#include <poll.h>
#include <time.h>
#include <fcntl.h>
#include <CommonCrypto/CommonDigest.h>

#define LINK_MAX_TRIES 30
#define LINK_MAX_PPS   20000   // (30 Nov: video over the link, hle_sharelink.c: ~2500 packets a second per 20 Mbit/s)
#define LINK_TIMEOUT_S 15
// (lab experiment, BUG-031) DM_NET_LINK_TIMEOUT=<seconds, 15..600>: how long a silent link is kept, read at each check (DM_CTL "env ..." works live). Unset: LINK_TIMEOUT_S
static int link_timeout_s(void) { const char *e = getenv("DM_NET_LINK_TIMEOUT"); int v = e ? atoi(e) : 0; return v > LINK_TIMEOUT_S && v <= 600 ? v : LINK_TIMEOUT_S; }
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
    uint8_t in[17 + 32], h[32]; memcpy(in, "orbitals-friend-1", 17); memcpy(in + 17, S, 32); CC_SHA256(in, sizeof in, h); memcpy(fp, h, 10);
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
void dm_rdv_tick(int linked); void dm_rdv_kick(void) __attribute__((weak));
#define MAX_CAND 48   // (27 Dec, BUG-088: 16; old addresses pushed the new one out)
static struct sockaddr_in6 g_cand[MAX_CAND]; static int g_ncand;   // addresses the meeting point found: HELLOs go to each until one proves the code
void dm_ldn_link_lost(void);
void dm_ldn_link_up(void);
int dm_fs_split_now(void) __attribute__((weak));
void dm_front_sync_banner(const char *msg) __attribute__((weak));

// Choices (local, 30 Nov 2026, android/PLAN_views_launcher.md step 3): after the link is up each app sends its launcher choices, message 0xC1 "v1 full=<0|1>
// share=<0|1> eff=<0|1> ch=<chapter|any> reached=<n>", once a second for 10 s. The game's virtual network starts only when both agree (or 3 s with nothing: an
// older app). Both judge the same way, so a Quick Match pair that is not allowed drops the link on both sides and keeps looking (that address ignored for the run: a restarted app has a new port);
// with a room or friend code the link stays and the difference is logged and shown (dm_link_note)
typedef struct { int got, full, share, eff, reached, step, max, two; char ch[40], cp[80]; } caps_t;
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
        else if (!strncmp(q, "step=", 5)) c->step = atoi(q + 5);
        else if (!strncmp(q, "max=", 4)) c->max = atoi(q + 4);
        else if (!strncmp(q, "two=", 4)) c->two = atoi(q + 4);   // knows 0xC6 (both directions proven)
        else if (!strncmp(q, "ch=", 3)) strlcpy(c->ch, q + 3, sizeof c->ch);
        else if (!strncmp(q, "cp=", 3)) strlcpy(c->cp, q + 3, sizeof c->cp);
    }
    c->got = 1;
}
static int g_rate = 30;   // what rate_agree() set
static int g_fast, g_down, g_down_tx; static double g_down_t;   // this link agreed on 60 (each side then draws its own view and sends it as video); it went down to 30 (rate_watch)
// (25 Dec, user) This save has seen the credits: its HighestCheckpointName names the bonus episode. Read from the save itself, at most every 15 s, so it is noticed while playing too
// (share_apple.m send_info tells an ExoLink app, which may then choose the bonus episode in Quick Match). Not checked against a finished save yet
int dm_save_finished(void) {
    static _Atomic int done; static _Atomic long at; if (atomic_load(&done)) return 1;
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); long was = atomic_load(&at); if (was && ts.tv_sec - was < 15) return 0;
    atomic_store(&at, (long)ts.tv_sec + 1); const char *r = getenv("DM_SAVE"); if (!r || !*r) return 0;
    static const char *const sub[] = {"save/ProfileSave", "ProfileSave"};
    for (int i = 0; i < 2; i++) {
        char p[1100]; snprintf(p, sizeof p, "%s/%s", r, sub[i]); FILE *f = fopen(p, "rb"); if (!f) continue;
        static const char key[] = "HighestCheckpointName"; size_t cap = 4u << 20; char *b = malloc(cap); size_t n = b ? fread(b, 1, cap, f) : 0; fclose(f);
        char *k = n ? memmem(b, n, key, sizeof key - 1) : NULL; size_t left = k ? (size_t)(b + n - k) : 0; if (left > 260) left = 260;
        int hit = k && (memmem(k, left, "HangOut", 7) || memmem(k, left, "Hangout", 7) || memmem(k, left, "Credits", 7)); free(b);
        if (hit) { atomic_store(&done, 1); LOG("[net] saves: this save has reached the credits"); return 1; }
    }
    return 0;
}
static void caps_mine(void) {
    const char *e; g_me.full = !((e = getenv("DM_LITE")) && atoi(e) > 0);
    g_me.share = (e = getenv("DM_NET_ALLOW_SHARE")) && atoi(e) > 0; g_me.eff = (e = getenv("DM_NET_EFFICIENCY")) && atoi(e) > 0; if (g_me.eff) g_me.share = 1;
    if (!(e = getenv("DM_SHARE_ONLINE")) || atoi(e) <= 0) {} else g_me.share = 1;   // an Online GameShare host shares
    g_me.step = (e = getenv("DM_FPS_TARGET")) && atoi(e) > 0 ? atoi(e) : 0;   // steps of this game a second (fullsplit_apple.c apply_env made it 30 or less for online play; 0: not known)
    // (24 Dec, user) 60 online when both devices can: every game starts at 30; "max=60" offers more (DM_NET_60=1, off by default, untested puzzles). rate_agree() below
    if (g_rate == 60) g_me.step = 30;   // (agreed with an earlier partner: the next one is judged from 30 again)
    g_me.max = (e = getenv("DM_NET_60")) && atoi(e) > 0 && g_me.full && g_me.step == 30 ? 60 : g_me.step;
    g_me.reached = (e = getenv("DM_NET_REACHED")) ? atoi(e) : 0;
    strlcpy(g_me.ch, (e = getenv("DM_NET_CHAPTER")) && *e ? e : "any", sizeof g_me.ch);
    strlcpy(g_me.cp, (e = getenv("DM_NET_CHECKPOINT")) && *e && !strchr(e, ' ') ? e : "-", sizeof g_me.cp);   // the save's HighestCheckpointName (launcher)
}
static void caps_send(void) {   // caller holds g_lm
    // (25 Dec, user) "Each device draws one player" is a wish, never a condition: it is only told to a full game that shares, which then sends its picture. Everyone else sees an
    // ordinary sharing game that draws both views (0.0.22 and older turn an app away that says eff=1 to them). Sent once a second, so the partner's own choices are known by the next one
    int eff = g_me.eff && g_them.got && g_them.full && g_them.share;
    char t[160]; int n = snprintf(t + 1, sizeof t - 1, "v1 full=%d share=%d eff=%d ch=%s reached=%d step=%d max=%d cp=%s", g_me.full, g_me.share, eff, g_me.ch, g_me.reached, g_me.step, g_me.max, g_me.cp);
    if (n > 0 && (size_t)n + 8 < sizeof t) n += snprintf(t + 1 + n, sizeof t - 1 - (size_t)n, " two=1");
    t[0] = (char)0xC1; seal_send_fwd(t, (size_t)n + 1);
}
// (24 Dec) Games at 30 and at 60 steps a second get out of step at once (puzzles, BUG-056): such a pair does not start at all, whatever the way they met. An app that does not say
// its step (0: older) is taken as before; 20 and 24 go with 30
static int step_clash(const caps_t *a, const caps_t *b) { return a->full && b->full && a->step > 0 && b->step > 0 && (a->step > 45) != (b->step > 45); }
// Allowed? 1 yes; 0 no, with why. A lite app needs a sharing partner; a later chapter needs one who reached it
static int caps_judge(const caps_t *a, const caps_t *b, char *why, size_t wn) {
    for (int k = 0; k < 2; k++) { const caps_t *x = k ? b : a, *y = k ? a : b;
        if (!x->full && !(y->full && y->share)) { snprintf(why, wn, "a lite app needs a partner who allows screen share"); return 0; }
    }
    if (step_clash(a, b)) { snprintf(why, wn, "One game runs at %d frames a second, the other at %d. Choose 30 on both devices and start again.", a->step, b->step); return 0; }
    int ca = chapter_index(a->ch), cb = chapter_index(b->ch);
    if (ca >= 0 && cb >= 0 && ca != cb) { snprintf(why, wn, "different starting chapters (%s, %s)", a->ch, b->ch); return 0; }
    int c = ca >= 0 ? ca : cb;
    if (c >= 0 && (!a->full || a->reached <= c) && (!b->full || b->reached <= c)) { snprintf(why, wn, "neither save has reached %s", a->ch[0] && strcmp(a->ch, "any") ? a->ch : b->ch); return 0; }
    return 1;
}
// Both offer 60: both games go to 60 before the game's network starts, by the same rule on both sides; anything else (an older app names no max): 30
int dm_fps_target_live(int t) __attribute__((weak));
static int rate_agreed(const caps_t *a, const caps_t *b) { return a->full && b->full && a->max >= 60 && b->max >= 60 ? 60 : 30; }
static void rate_agree(void) {
    int r = g_them.got ? rate_agreed(&g_me, &g_them) : 30; if (r == g_rate || !dm_fps_target_live) return;
    g_rate = dm_fps_target_live(r); g_fast = g_rate == 60; LOG("[net] link: both games run at %d (this app offers %d, the other %d)", g_rate, g_me.max, g_them.max);
}
// (24 Dec, user) One of the two does not hold 60 in play: both go to 30 for the rest of this link (message 0xC5 "v1 rate=30", said ten times in ten seconds). Measured over 2 s; four
// slow ones in a row count (loading, a covered window or one hitch do not). Caller holds g_lm
extern _Atomic unsigned dm_fps_ticks __attribute__((weak));
static void rate_down(const char *why) {
    if (g_down || g_rate != 60 || !dm_fps_target_live) return;
    g_down = 1; g_rate = dm_fps_target_live(30); LOG("[net] link: both games go down to 30: %s", why);
    void dm_front_notice(const char *, const char *) __attribute__((weak)); if (dm_front_notice) dm_front_notice("Now playing at 30 fps", why);
}
int dm_share_client_on(void) __attribute__((weak)); int dm_share_wide_set(void) __attribute__((weak));
static void rate_watch(double t) {
    // (25 Dec, user) a phone or handheld at home shows the other player's view: at 60 that is their video. Without it this device would draw two whole views at 60, so both games go to 30
    if (g_rate == 60 && !g_down && g_them.got && !g_them.share && dm_share_client_on && dm_share_client_on()) rate_down("A phone or handheld is connected, and the other player does not share their picture.");
    static double t0; static unsigned n0; static int slow;
    if (g_down && g_down_tx < 10 && t - g_down_t >= 1) { char m[16]; int k = snprintf(m + 1, sizeof m - 1, "v1 rate=30"); m[0] = (char)0xC5; seal_send(m, (size_t)k + 1); g_down_t = t; g_down_tx++; }
    if (g_rate != 60 || g_down || !&dm_fps_ticks) { t0 = 0; slow = 0; return; }
    unsigned n = atomic_load_explicit(&dm_fps_ticks, memory_order_relaxed);
    if (!t0) { t0 = t; n0 = n; return; }
    if (t - t0 < 2) return;
    double f = (n - n0) / (t - t0); int play = dm_fs_split_now ? dm_fs_split_now() : 0; t0 = t; n0 = n;
    static int force = -1; if (force < 0) { const char *e = getenv("DM_NET_60_SLOWTEST"); force = e ? atoi(e) : 0; }   // tests: every frame rate under this counts as slow
    slow = play && f >= 15 && f < (force ? force : 52) ? slow + 1 : 0;
    if (slow) LOG("[net] link: %.1f frames a second at 60 (%d of 4)", f, slow);
    if (slow >= 4) rate_down("This device could not keep up at 60 fps.");
}
// (25 Dec) An ExoLink partner: one game runs, here, and draws both players in turns. At online play's 30 each player got 15; no second game has to keep step, so it runs at 60 (30 each) while
// they are linked, and at 30 again without them (the next partner may have a game). One wide picture for both (DM_SHARE_WIDE) shows each player every frame: it stays at 30
static int g_lite60;
static void lite_rate(void) {   // caller holds g_lm
    int on = g_up && g_me.full && g_them.got && !g_them.full && g_verdict == 1 && !(dm_share_wide_set && dm_share_wide_set());
    if (on == g_lite60 || !dm_fps_target_live) return;
    g_lite60 = on; int t = dm_fps_target_live(on ? 60 : 30); LOG("[net] link: %s: the game runs at %d", on ? "an ExoLink player plays along" : "without an ExoLink player", t);
}
static const char *k_chapters[] = {"SettlementInterior", "FirstArrival", "MusicHulk", "ColourHulk", "GravityHulk", "PumpHulk", "CargoShip", "ShipGraveyard",
                                    "FactoryTrench", "SecretGardens", "TogenBossFight", "HangOut"};   // HangOut: the bonus episode after the credits   // (the launcher's Chapters.list order)
static int chapter_index(const char *ch) { for (size_t i = 0; i < sizeof k_chapters / sizeof *k_chapters; i++) if (!strcmp(ch, k_chapters[i])) return (int)i; return -1; }
static int banned(const struct sockaddr_in6 *a, double t) { for (int i = 0; i < g_nban; i++) if (g_ban[i].until > t && same_addr(&g_ban[i].a, a) && g_ban[i].a.sin6_port == a->sin6_port) return 1; return 0; }
// (views plan 4) Saves at different points: the player further behind (fewer chapters reached) is warned now and asked at the end of play (the launcher, Launcher.swift
// OnlineSave), through the marker file DM_NET_MISMATCH_FILE; only with "Update save at end of run" on (DM_NET_UPDATE_SAVE=1) and two full games
void dm_front_save_mismatch(void) __attribute__((weak));   // front_mac.m: the warning with its 5 s countdown (B / Esc leaves multiplayer)
static int save_check(void) {   // 1: the warning is shown   // caller holds g_lm, after an allowed verdict
    const char *u = getenv("DM_NET_UPDATE_SAVE"), *f = getenv("DM_NET_MISMATCH_FILE");
    if (!g_them.full || !g_me.full || !u || atoi(u) <= 0) return 0;
    if (g_me.reached >= g_them.reached) { if (strcmp(g_me.cp, g_them.cp)) LOG("[net] saves: this save at %s, the other at %s (this one not behind)", g_me.cp, g_them.cp); return 0; }
    LOG("[net] saves: this save (%s, %d chapters) is behind the other's (%s, %d): warned, asked at the end of play", g_me.cp, g_me.reached, g_them.cp, g_them.reached);
    if (f && *f) { FILE *fp = fopen(f, "w"); if (fp) { fprintf(fp, "%s %d %s %d\n", g_me.cp, g_me.reached, g_them.cp, g_them.reached); fclose(fp); } }
    if (dm_front_save_mismatch) dm_front_save_mismatch();
    return 1;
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
int dm_link_video_send(void) { pthread_mutex_lock(&g_lm); int r = g_up && (g_them.got ? (!g_them.full || g_them.eff || (g_fast && g_me.share)) : g_ldn_told); pthread_mutex_unlock(&g_lm); return r; }
int dm_link_video_recv(void) { pthread_mutex_lock(&g_lm); int r = !g_them.got || (g_fast && g_them.share) || (g_me.eff && g_them.full && g_them.share); pthread_mutex_unlock(&g_lm); return r; }
int dm_link_fast(void) { return g_fast && !g_down; }   // both games run at 60: this device draws its own view only (fullsplit_apple.c wide_native_tick)
int dm_link_partner_lite(void) { pthread_mutex_lock(&g_lm); int r = g_up && g_them.got && !g_them.full; pthread_mutex_unlock(&g_lm); return r; }   // (a lite app: it plays player 2 here)
int dm_link_note(char *out, size_t n) { pthread_mutex_lock(&g_lm); int r = g_note[0] != 0; if (out && n) strlcpy(out, g_note, n); pthread_mutex_unlock(&g_lm); return r; }
// Who hosts: the app whose save reached the chosen chapter when only one did; else the lower HELLO key. 1 this app, 0 the other, -1 not known
static int host_me(void) {
    if (g_them.got) { int c = chapter_index(strcmp(g_me.ch, "any") ? g_me.ch : g_them.ch);
        if (c >= 0) { int me = g_me.reached > c, th = g_them.full && g_them.reached > c; if (me != th) return me; } }
    return memcmp(g_Y, g_peer_Y, 32) < 0;
}

static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + t.tv_nsec / 1e9; }
// Synced cutscene / load barrier (0xC2): heartbeat every 100 ms + on state change so a faster host holds cutscene B-skip until the slower peer catches up / holds B.
#define SYNC_PLAY_WAIT_S 10
static _Atomic int g_sync_b_want;
static int g_peer_sync_got, g_peer_play, g_peer_b;
static double g_peer_sync_t, g_sync_tx_t;
static int g_sync_last_play = -1, g_sync_last_b = -1;
static void sync_send(int play, int b) {
    char t[64]; int n = snprintf(t + 1, sizeof t - 1, "v1 play=%d b=%d", play, b);
    t[0] = (char)0xC2; seal_send_fwd(t, (size_t)n + 1);
}
static void sync_parse(const char *t, size_t n) {
    char b[96]; if (n >= sizeof b) n = sizeof b - 1; memcpy(b, t, n); b[n] = 0;
    int play = 0, hold_b = 0;
    for (char *q = strtok(b, " "); q; q = strtok(NULL, " ")) {
        if (!strncmp(q, "play=", 5)) play = atoi(q + 5);
        else if (!strncmp(q, "b=", 2)) hold_b = atoi(q + 2);
    }
    g_peer_sync_got = 1; g_peer_play = play; g_peer_b = hold_b; g_peer_sync_t = now_s();
}
int dm_link_sync_filter_b(uint64_t *buttons) {
    static double b_hold_t0, wait_t0;
    static int hold_logged, go_logged;
    const char *en = getenv("DM_NET_SYNC_SKIP");
    if (en && !atoi(en)) return 0;
    pthread_mutex_lock(&g_lm);
    int active = g_up && g_ldn_told && !(g_them.got && !g_them.full);
    int pgot = g_peer_sync_got, pplay = g_peer_play, pb = g_peer_b;
    double pt = g_peer_sync_t;
    pthread_mutex_unlock(&g_lm);
    if (!active) { b_hold_t0 = 0; atomic_store(&g_sync_b_want, 0); if (dm_front_sync_banner) dm_front_sync_banner(NULL); return 0; }
    int play = dm_fs_split_now ? dm_fs_split_now() : 0;
    double now = now_s();
    if (play) {
        b_hold_t0 = 0; hold_logged = go_logged = 0; atomic_store(&g_sync_b_want, 0);
        if (dm_front_sync_banner) dm_front_sync_banner(pgot && !pplay && (now - pt < 5.0) ? "Waiting for partner to finish loading\xe2\x80\xa6" : NULL);
        return 0;
    }
    if (!(*buttons & DM_BTN_B)) {
        b_hold_t0 = 0; hold_logged = go_logged = 0; atomic_store(&g_sync_b_want, 0);
        if (dm_front_sync_banner) dm_front_sync_banner(NULL);
        return 0;
    }
    if (!b_hold_t0) { b_hold_t0 = now; wait_t0 = 0; }   // each hold waits anew
    if (now - b_hold_t0 < 0.35) return 0;   // short menu Back tap passes straight through
    atomic_store(&g_sync_b_want, 1);
    // (23 Dec) A partner still in play when this app is already in the cutscene is a few seconds behind; one that says so for longer is wrong about it (the RP6's first
    // port said "play" all through the movie) or has moved on: the skip must not be held back without an end
    if (!pplay || !(pgot && now - pt < 5.0)) wait_t0 = 0; else if (!wait_t0) wait_t0 = now;
    if (pgot && (now - pt < 5.0)) {
        if ((!pplay && pb) || (wait_t0 && now - wait_t0 > SYNC_PLAY_WAIT_S)) {
            if (!go_logged) { go_logged = 1; hold_logged = 0; LOG("[net] sync: both peers holding B in cutscene \xe2\x80\x94 skipping in lockstep"); }
            if (dm_front_sync_banner) dm_front_sync_banner(NULL);
            return 0;
        }
        *buttons &= ~DM_BTN_B;
        if (!hold_logged) { hold_logged = 1; go_logged = 0; LOG("[net] sync: holding cutscene B-skip until partner catches up / holds B"); }
        if (dm_front_sync_banner) dm_front_sync_banner("Waiting for partner to hold B to skip\xe2\x80\xa6");
        return 1;
    }
    return 0;
}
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
    memset(o, 0, sizeof *o); o->sin6_len = sizeof *o; o->sin6_family = AF_INET6; o->sin6_port = htons((uint16_t)atoi(port));
    struct in_addr v4;
    if (inet_pton(AF_INET, host, &v4) == 1) { o->sin6_addr.s6_addr[10] = 0xff; o->sin6_addr.s6_addr[11] = 0xff; memcpy(&o->sin6_addr.s6_addr[12], &v4, 4); return 1; }
    return inet_pton(AF_INET6, host, &o->sin6_addr) == 1;
}

// Traffic (local, user 2026-11-29: how much data the two games share): bytes and packets on the wire each way (UDP payload, the 25-byte seal included) and the game's own
// bytes inside them (keep-alives and hellos left out), logged every 10 s while the link is up ("[net] traffic"). Under g_lm, except g_rx_* (the link thread's alone)
// (27 Dec 2026, BUG-088) A silent link looks for a new way: a phone that goes from the Wi-Fi to the mobile network has another address, and neither side could reach the other until the link was
// given up. After SEEK_S without a packet both sides announce and search again beside the link and send sealed packets to every address known; the first that is answered moves the link there
// (the keys stay, so nobody else can). Both games wait meanwhile (the pause of BUG-031, told to the partner too), at most seek_hold_s. DM_NET_SEEK=0: off
#define SEEK_S 2.5
static int g_seek, g_seek_hold; static double g_seek_t, g_seek_tx_t;
static int seek_enabled(void) { const char *e = getenv("DM_NET_SEEK"); return !e || atoi(e) > 0; }
static int seek_hold_s(void) { const char *e = getenv("DM_NET_SEEK_S"); int v = e ? atoi(e) : 0; return v >= 5 && v <= 600 ? v : 60; }
static uint64_t g_tx_b, g_tx_p, g_tx_game, g_rx_b, g_rx_p, g_rx_game; static double g_traffic_t;
static void send_raw(const void *p, size_t n) { if (g_s >= 0 && g_peer_known) { sendto(g_s, p, n, 0, (const struct sockaddr *)&g_peer, sizeof g_peer); g_tx_b += n; g_tx_p++; } }
#ifndef SEEK_QUICK_S
#define SEEK_QUICK_S 45   // Quick Match: anybody may say hello, so a silent partner keeps its place this long; a room or friend code proves who it is
#endif
static int quick_match(void) { const char *q = getenv("DM_NET_QUICK"); return q && atoi(q) > 0; }
// (27 Dec, BUG-088) A changed network can carry packets one way only: the iPhone heard the Mac, took that for the link restored, its game ran on and left; the Mac heard nothing for a minute.
// 0xC6 <bits>: 1 "I hear you", 2 "I am asking" (a silent link's search; answered at once). The search and the wait end when the partner has said that it hears this app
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
    if (g_seek && n && ((const uint8_t *)p)[0] == 0xD5) { pthread_mutex_unlock(&g_lm); return; }   // no video into a silent link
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
// (27 Dec, BUG-088) a link given up: a new key too. With the old one a partner that was still searching took this app's HELLO for a repeat and never answered it (both waited until it gave up as
// well), and two apps that met again made the same session keys with their packet counters back at 0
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

// Partner pause (0xC3, lab, BUG-031): an app that goes to the background is suspended by the system, so its game stops answering and the other game ends the session.
// The leaving app says "v1 id=<n> paused=1 hold=<s>" before its clock is frozen; the other app holds its own game's clock too (DM_CLOCK_PEER_PAUSE), shows a card with
// "Stop waiting", and keeps the silent link until paused=0 (repeated for 3 s after the return), "Stop waiting", or hold seconds. Then a wait that ended without the partner
// counts as a lost link. id: a late packet of a pause that is over changes nothing. An older app drops the message: as before. DM_NET_PAUSE=0 turns it off, DM_NET_PAUSE_S=<s> the limit
static pause_t g_pause; static _Atomic int g_pause_stop;
void dm_front_partner_pause(int on, int seconds) __attribute__((weak));   // the front end's card
static int pause_enabled(void) { const char *e = getenv("DM_NET_PAUSE"); return !e || atoi(e) > 0; }
static int pause_hold_s(void) { const char *e = getenv("DM_NET_PAUSE_S"); int v = e ? atoi(e) : 0; return v >= 5 && v <= 600 ? v : PAUSE_HOLD_S; }
static void pause_send(int on) {   // caller holds g_lm
    char t[64]; int n = snprintf(t + 1, sizeof t - 1, "v1 id=%d paused=%d hold=%d", g_pause.self_id, on, g_seek ? seek_hold_s() : pause_hold_s());
    t[0] = (char)0xC3; seal_send(t, (size_t)n + 1); g_pause.self_tx_t = now_s();
}
static void pause_game(int on, int seconds) {   // on 2: the connection is lost for the moment (another card)
      // the waiting side's game and card; never under g_lm
    if (on) { dm_audren_pause(1); dm_audio_pause(1); guest_clock_freeze_for(DM_CLOCK_PEER_PAUSE, 1); }
    else { guest_clock_freeze_for(DM_CLOCK_PEER_PAUSE, 0); dm_audio_pause(0); dm_audren_pause(0); }
    if (dm_front_partner_pause) dm_front_partner_pause(on, seconds);
}
static int g_held;   // 0 the game runs, 1 the partner is paused, 2 the link looks for a new way (link thread only)
static void hold_update(int seconds) {   // never under g_lm
    pthread_mutex_lock(&g_lm); int want = g_pause.peer_on ? 1 : g_seek && g_seek_hold ? 2 : 0; pthread_mutex_unlock(&g_lm);
    if (want == g_held) return;
    int was = g_held; g_held = want;
    if (!was || !want) pause_game(want, seconds); else if (dm_front_partner_pause) dm_front_partner_pause(want, seconds);
}
void dm_link_pause_stop(void) { atomic_store(&g_pause_stop, 1); }   // "Stop waiting"
// The front end's lifecycle: 1 before the game's clock is frozen for the background, 0 on the way back (before the clock runs again)
void dm_link_background(int on) {
    pthread_mutex_lock(&g_lm);
    if (on) {
        if (pause_enabled() && g_up && g_ldn_told && !(g_them.got && !g_them.full) && !g_pause.self_on) {
            g_pause.self_on = 1; g_pause.self_id++; g_pause.self_t = now_s(); g_pause.self_back_t = 0;
            for (int i = 0; i < 3; i++) pause_send(1);
            LOG("[net] pause: this app goes to the background: the partner is asked to wait (%d s)", pause_hold_s());
        }
    } else if (g_pause.self_on) {
        double t = now_s(), away = t - g_pause.self_t; g_pause.self_on = 0; g_pause.self_back_t = t; g_last_auth = t;   // the silence was ours: the link gets its usual time again
        for (int i = 0; i < 3; i++) pause_send(0);
        LOG("[net] pause: this app is back after %.1f s", away);
    }
    pthread_mutex_unlock(&g_lm);
}

static void *link_thread(void *arg) {
    (void)arg; uint8_t buf[25 + LINK_MTU + 64], pt[LINK_MTU]; double win_t = now_s(); unsigned win_n = 0;
    for (;;) {
        struct pollfd pf = {.fd = g_s, .events = POLLIN};
        pthread_mutex_lock(&g_lm); int sync_fast = g_up && g_ldn_told; pthread_mutex_unlock(&g_lm);
        int r = poll(&pf, 1, sync_fast ? 100 : 250); double t = now_s();
        dm_rdv_tick(g_up && !g_seek && !(seek_enabled() && !g_pause.self_on && t - g_last_auth > SEEK_S));
        pthread_mutex_lock(&g_lm);
        if (!g_up && !g_gave_up && t - g_last_hello_sent > 0.25) send_hello();
        if (g_up && t - g_last_keepalive > 1.0) { uint8_t k = 'K'; seal_send(&k, 1); g_last_keepalive = t; }
        lite_rate();
        if (g_up && t - g_up_t < 10 && t - g_caps_t >= 1.0) { g_caps_t = t; caps_send(); }
        {   // (24 Dec) a refused pair (games at 30 and 60): the reason again every 25 s, the first may come during the opening film
            static double said; void dm_front_notice(const char *, const char *) __attribute__((weak));
            if (!(g_up && !g_verdict)) said = t; else if (t - said > 25) { said = t; if (dm_front_notice) dm_front_notice("These two games cannot play together", g_note); }
        }
        if (g_up && g_ldn_told) {
            rate_watch(t);
            int sp = dm_fs_split_now ? dm_fs_split_now() : 0, sb = atomic_load(&g_sync_b_want);
            if (sp != g_sync_last_play || sb != g_sync_last_b || t - g_sync_tx_t >= 0.1) {
                g_sync_last_play = sp; g_sync_last_b = sb; g_sync_tx_t = t; sync_send(sp, sb);
            }
        }
        if (g_up && !g_ldn_told && (g_verdict == 1 || (g_verdict < 0 && !g_them.got && t - g_up_t > 3))) {   // the game's network starts
            rate_agree(); g_ldn_told = 1; if (g_verdict < 0) LOG("[net] link: no choices from the other app in 3 s (an older app): playing as before");
            pthread_mutex_unlock(&g_lm); dm_ldn_link_up(); continue;
        }
        if (!g_traffic_t) g_traffic_t = t;
        if (t - g_traffic_t >= 10) { double d = t - g_traffic_t;
            if (g_up) LOG("[net] traffic (%.0f s): out %.1f kB/s in %.0f packets/s (game %.1f kB/s), in %.1f kB/s in %.0f packets/s (game %.1f kB/s); %.2f Mbit/s both ways", d,
                          g_tx_b / d / 1000, g_tx_p / d, g_tx_game / d / 1000, g_rx_b / d / 1000, g_rx_p / d, g_rx_game / d / 1000, (g_tx_b + g_rx_b) * 8 / d / 1e6);
            g_tx_b = g_tx_p = g_tx_game = g_rx_b = g_rx_p = g_rx_game = 0; g_traffic_t = t; }
        if (g_up && g_pause.self_on && t - g_pause.self_tx_t > 0.25) pause_send(1);   // until the system suspends this app
        if (g_up && g_pause.self_back_t && t - g_pause.self_tx_t > 0.25) { if (t - g_pause.self_back_t < 3) pause_send(0); else g_pause.self_back_t = 0; }
        int seek_stop = atomic_load(&g_pause_stop) && !g_pause.peer_on;
        {   int stop = atomic_exchange(&g_pause_stop, 0), up = g_up; double waited = t - g_pause.peer_t;
            if (pause_tick(&g_pause, t, stop || !up) == PAUSE_GAVE_UP) {   // !up: the partner's app was restarted (a new key exchange replaced the silent link)
                // the link itself stays (up): the game's own goodbye still goes out, and an app that comes back is told at once (PAUSE_TELL_ENDED) instead of playing on alone
                pthread_mutex_unlock(&g_lm);
                LOG("[net] pause: waited %.1f s, %s: the session ends", waited, stop ? "the player stopped waiting" : up ? "the partner did not come back" : "the partner's app was restarted");
                g_seek = 0; hold_update(0); dm_ldn_link_lost(); continue;
            }
        }
        if (g_up && seek_enabled() && !g_pause.self_on && !g_seek && t - g_last_auth > SEEK_S) {
            g_seek = 1; g_seek_t = t; g_seek_tx_t = 0; g_one_way = 0; g_seek_hold = pause_enabled() && g_me.full && g_ldn_told && !g_pause.peer_on && !(g_them.got && !g_them.full) && !(g_pause.gave_up_id && g_last_auth <= g_pause.gave_up_t);
            if (g_seek_hold) g_pause.self_id++;   // the partner may still hear us: its game waits too
            LOG("[net] link: silent for %.1f s: looking for the other player at a new address%s", t - g_last_auth, g_seek_hold ? ", the game waits" : ""); if (dm_rdv_kick) dm_rdv_kick();
            pthread_mutex_unlock(&g_lm); hold_update(seek_hold_s()); continue;
        }
        if (g_seek && g_up && t - g_seek_tx_t > 0.5) { g_seek_tx_t = t; uint8_t k = 'K'; seal_send(&k, 1); hear_send(t, 1); if (g_seek_hold) pause_send(1);
            if (!quick_match() || t - g_last_auth > SEEK_QUICK_S) send_hello(); }
        if (g_seek && g_seek_hold && g_up && (seek_stop || t - g_seek_t + SEEK_S > seek_hold_s())) {
            drop_link(); g_seek = 0; LOG("[net] link: %s after %.0f s: lost", seek_stop ? "the player stopped waiting" : g_one_way ? "the other player is heard but does not hear this app" : "no new way to the other player", t - g_seek_t + SEEK_S);
            pthread_mutex_unlock(&g_lm); hold_update(0); dm_ldn_link_lost(); continue;
        }
        if (g_seek && !g_up) { g_seek = 0; pthread_mutex_unlock(&g_lm); hold_update(0); continue; }   // a new key exchange replaced the silent link
        if (g_up && !(g_seek && g_seek_hold) && !g_pause.self_on && !g_pause.peer_on && (g_seek ? t - g_seek_t + SEEK_S : t - g_last_auth) > (g_pause.gave_up_id && g_last_auth <= g_pause.gave_up_t ? 600 : g_seek && seek_hold_s() > link_timeout_s() ? seek_hold_s() : link_timeout_s())) {   // (an ExoLink partner: nobody's game waits, the link does)
            drop_link(); LOG("[net] link: no packet from the other player for %.0f s: lost", t - g_last_auth);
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
            uint64_t c; memcpy(&c, buf + 1, 8); uint8_t nonce[24] = {0}; memcpy(nonce, &c, 8); size_t pn = (size_t)n - 25; int back = 0;
            if (crypto_aead_unlock(pt, buf + 9, g_krecv, nonce, buf, 1, buf + 25, pn) || !replay_ok(c)) { pthread_mutex_unlock(&g_lm); continue; }
            int c6 = pn == 2 && pt[0] == 0xC6 ? pt[1] : -1;
            if (g_seek && g_up && g_them.two && !(c6 > 0 && (c6 & 1))) {
                if (!g_one_way) { g_one_way = 1; LOG("[net] link: the other player is heard again after %.1f s; waiting until they hear this app", t - g_seek_t + SEEK_S); g_seek_tx_t = 0; }
            } else if (g_seek && g_up) { LOG("[net] link: the other player answers again after %.1f s%s", t - g_seek_t + SEEK_S, g_them.two ? " (both directions)" : ""); g_seek = 0; if (g_seek_hold) { g_pause.self_back_t = t; pause_send(0); } back = 1; }
            g_last_auth = t;
            int came_up = 0;
            if (!g_up) { char a[80]; g_up = 1; g_tries = 0; came_up = 1; const char *q = getenv("DM_NET_QUICK"); int quick = q && atoi(q) > 0;
                         g_up_t = t; g_caps_t = 0; g_them.got = 0; g_pause.peer_done_id = g_pause.gave_up_id = 0; g_verdict = -1; g_ldn_told = 0; g_note[0] = 0; g_fast = g_down = g_down_tx = 0;
                         LOG("[net] link: up with %s (%s, packets encrypted)%s", addr_str(&from, a, sizeof a), g_friend ? "the friend's key proven" : quick ? "Quick Match" : "room code proven",
                             quick ? (memcmp(g_Y, g_peer_Y, 32) < 0 ? "; this app hosts" : "; this app joins") : ""); }
            (void)came_up;
            if (!same_addr(&from, &g_peer) || from.sin6_port != g_peer.sin6_port) { char a[80]; g_peer = from; g_peer_known = 1; LOG("[net] link: the other player moved to %s", addr_str(&from, a, sizeof a)); }
            if (back) { pthread_mutex_unlock(&g_lm); hold_update(0); pthread_mutex_lock(&g_lm); }
            if (c6 >= 0) { if ((c6 & 2) && !g_seek && t - g_ask_tx_t > 0.1) hear_send(t, 0); pthread_mutex_unlock(&g_lm); continue; }
            if (pn >= 2 && pt[0] == 0xC2) {
                sync_parse((const char *)pt + 1, pn - 1);
                pthread_mutex_unlock(&g_lm); continue;
            }
            if (pn >= 2 && pt[0] == 0xC3) {   // the partner's app is paused / back
                int ch = pause_enabled() && g_ldn_told ? pause_parse(&g_pause, (const char *)pt + 1, pn - 1, t) : PAUSE_NONE, hold = g_pause.peer_hold; double waited = t - g_pause.peer_t;
                pthread_mutex_unlock(&g_lm);
                if (ch == PAUSE_BEGIN) { LOG("[net] pause: the partner's app is paused: this game waits (%d s at most)", hold); hold_update(hold); }
                else if (ch == PAUSE_TELL_ENDED) { char m[48]; int k = snprintf(m + 1, sizeof m - 1, "v1 id=%d ended=1", g_pause.gave_up_id); m[0] = (char)0xC3; dm_link_send(m, (size_t)k + 1); }
                else if (ch == PAUSE_ENDED) { LOG("[net] pause: the partner stopped waiting: the session has ended"); dm_ldn_link_lost(); }
                else if (ch == PAUSE_BACK) { LOG("[net] pause: the partner is back after %.1f s: the game goes on", waited); hold_update(0); }
                continue;
            }
            if (pn >= 2 && pt[0] == 0xC5) { rate_down("The other device cannot play at 60 fps at the moment."); pthread_mutex_unlock(&g_lm); continue; }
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
                    if (!ok) { void dm_front_link_note(const char *) __attribute__((weak)); snprintf(g_note, sizeof g_note, "%s", why); if (dm_front_link_note && !step_clash(&g_me, &g_them)) dm_front_link_note(why); }
                    if (g_me.eff && g_them.full && !g_them.share) LOG("[net] link: the other app sends no picture: this app draws both views (dm_link_video_recv)");
                    g_verdict = step_clash(&g_me, &g_them) ? 0 : 1;   // 0: the game's network never starts (g_ldn_told)
                    if (!g_verdict) { LOG("[net] link: the games' steps differ (%d, %d): the game does not start", g_me.step, g_them.step); pthread_mutex_unlock(&g_lm);
                        void dm_front_notice(const char *, const char *) __attribute__((weak)); if (dm_front_notice) dm_front_notice("These two games cannot play together", why); continue; }
                    int warned = save_check();
                    if (ok && !g_them.full && g_me.full) { void dm_front_notice(const char *, const char *) __attribute__((weak));   // a lite app: this Mac hosts it in the game's local GameShare
                        LOG("[net] link: the other player uses the lite app: it plays player 2 through the game's local GameShare");
                        (void)dm_front_notice; }   // (27 Dec, BUG-077) online_any.c tells the player and starts the shared game from Play Online
                    else if (ok && !warned && g_them.full && g_me.full) { void dm_front_notice(const char *, const char *) __attribute__((weak));   // (25 Dec) which menu to open was not said anywhere
                        int dm_ldn_hosting(void) __attribute__((weak));
                        // (25 Dec, user) each player their own part; both may press Play Online (hle_ldnnet.c both_host)
                        const char *re = getenv("DM_NET_ROLE"); int host = re && !strcmp(re, "host") ? 1 : re && !strcmp(re, "join") ? 0 : host_me(), in = dm_ldn_hosting && dm_ldn_hosting();
                        if (dm_front_notice) dm_front_notice("Another player has been found", host ? in ? "They will join you automatically." : "Open Play Online in the game now. The other player will join you automatically."
                                                             : in ? "You will join their game automatically." : "Stay in the main menu. You will be invited automatically."); }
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
    struct sockaddr_in6 a = {.sin6_len = sizeof a, .sin6_family = AF_INET6, .sin6_port = htons(bind_p ? (uint16_t)atoi(bind_p) : 0)};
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
