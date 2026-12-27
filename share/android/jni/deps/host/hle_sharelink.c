// Orbitals Share over the online link (local, 2026-11-30, android/PLAN_multiplayer_video.md G3; same file in the Mac lab and Banana Native).
// Online play already has ONE encrypted UDP link between the two apps (ldn_link.c: room code / friend key exchange, NAT hole punching through the meeting point).
// With DM_SHARE_LINK=1 each app's share sender and share receiver talk through that link instead of their own TCP connection: whatever matchmaking connects,
// the video reaches, with no second port, address or server. The share code is unchanged: it gets one end of a local socket pair (share_link_open) and speaks
// the normal framed protocol (share/PROTOCOL.md) into it; this bridge carries it:
//   VIDEO messages  cut into <= SL_PAY-byte packets with a sequence number, paced, kept for resends; the receiving bridge reassembles them in order, asks for a
//                   lost packet at once (NACK, up to 3 times), skips a frame that cannot be completed within SL_GIVEUP_MS and asks for a key frame
//   other messages  one packet each (hello, view, ping / pong, settings, layout, key frame requests: small, repeated or harmless to lose)
// Packets (inside the link's encryption, first byte 0xD5 so ldn_link.c tells them from the game's messages; byte 2 = the role the packet is FOR: 0 the receiver,
// 1 the sender):
//   D5 'V' to flags 0, u32 seq, u32 frame id, u16 index, u16 count, u64 0, data (flags: bit 0 key frame, bit 1 stream 1; data = the VIDEO payload: flags, pts, Annex B)
//   D5 'C' to 0, one share message: u8 type, payload           D5 'N' to 0, u16 n, u16 0, u32 seq[n]           D5 'K' to 0 (key frame please)
#include "hle.h"
#include <pthread.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <time.h>
#include <unistd.h>
#include <sys/socket.h>

void dm_link_send(const void *p, size_t n);   // ldn_link.c
int dm_link_up(void);
int dm_link_partner_lite(void);   // ldn_link.c (views plan 3: a lite partner of a sharing host gets the sound too)

#ifdef MSG_NOSIGNAL
#define SL_NOSIG MSG_NOSIGNAL
#else
#define SL_NOSIG 0
#endif
#define SL_PAY 1100          // fits a 1280-byte IPv6 minimum MTU path with the link's and UDP's headers
#define SL_HDR 24
#define SL_HIST 4096
#define SL_GIVEUP_MS 150
enum { R_RECV = 0, R_SEND = 1, MSG_VIDEO = 0x02, MSG_KEYFRAME = 0x12 };

static uint64_t sl_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }
static uint64_t sl_ns(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec; }
// "Video in online play" (user 30 Nov: on by default): only in online play (DM_NET_LAN=1), unless DM_SHARE_LINK=0; never in local play (a phone's GameShare
// player 2 stays a player; a dual-screen device's second screen stays the game's)
int dm_share_link_on(void) { const char *e = getenv("DM_SHARE_LINK"), *n = getenv("DM_NET_LAN"); return (!e || !*e || atoi(e) > 0) && n && atoi(n) > 0; }

typedef struct frame { struct frame *next; size_t n; uint8_t d[]; } frame;   // a VIDEO payload waiting for the pacer
typedef struct { uint32_t seq; uint16_t n; uint8_t b[SL_HDR + SL_PAY]; } hpkt;
typedef struct { int count, got, key; uint32_t fid; uint64_t t0; size_t bytes; uint8_t **parts; uint16_t *lens; } asmb;
#define SL_ASM 64
typedef struct { uint32_t seq; uint64_t born, t; int tries; } miss;
#define SL_MISS 1024

typedef struct {
    int role, fd;                       // fd: this bridge's end of the socket pair (-1: closed)
    uint64_t gen; pthread_mutex_t wmu;  // writes into fd (several threads)
    // sender role
    pthread_mutex_t qmu; pthread_cond_t qcv; frame *qh, *qt; size_t qbytes; int drop_to_key;
    uint32_t seq, fid[2]; hpkt *hist; pthread_mutex_t hmu;
    // receiver role
    pthread_mutex_t amu; asmb a[2][SL_ASM]; int64_t next[2]; int64_t maxfid[2]; uint64_t blocked[2]; int64_t highest; miss m[SL_MISS]; int nm; uint64_t last_key_ask;
    uint64_t st_pk, st_nack, st_rec, st_lost, st_skip, st_frames, st_resent;
    uint32_t r_pk, r_nack, r_lost, r_skip;   // receiver: since the last report (R); sender: summed reports since the last rate decision
    int kbps, kbps_max, calm;   // sender: the rate asked of the app (G1)
    // (27 Dec, BUG-087: a phone's uplink of ~3 Mbit/s got 76: re-sends without a limit, a key frame every 300 ms, a start at the ceiling)
    double rs_tok; uint64_t rs_t, st_held;   // sender: re-sends live on a quarter of the video's rate; asks beyond it are not answered
    int32_t d_base, d_prev; uint64_t d_t; int d_have; uint32_t d_min, d_n, r_delay, r_reps;   // receiver: how much longer than at best even the quickest packet of the last 250 ms travelled (a queue that stays; 4G's own jitter of 50 to 100 ms is none); sender: the sum of the reports since the last decision, their number
    uint32_t rtt;   // receiver: ask to answer, ms (BUG-087: over 4G 200 and more; asking again after 40 ms and giving up after 150 made every repeat useless)
    uint64_t key_wait, w_t; uint32_t w_pk, w_miss; int heavy;   // receiver: key frame asks back off while nothing completes; heavy: over 30 % missing in the last half second, no re-asks
} bridge;
static bridge g_b[2];
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

static void sl_init(void) {
    for (int r = 0; r < 2; r++) { bridge *b = &g_b[r]; memset(b, 0, sizeof *b); b->role = r; b->fd = -1;
        pthread_mutex_init(&b->wmu, NULL); pthread_mutex_init(&b->qmu, NULL); pthread_cond_init(&b->qcv, NULL); pthread_mutex_init(&b->hmu, NULL); pthread_mutex_init(&b->amu, NULL);
        b->next[0] = b->next[1] = -1; b->maxfid[0] = b->maxfid[1] = -1; b->highest = -1; }
    g_b[R_SEND].hist = calloc(SL_HIST, sizeof(hpkt));
}
static void link_out(const uint8_t *p, size_t n) { if (dm_link_up()) dm_link_send(p, n); }
static void put_framed(bridge *b, uint8_t type, const uint8_t *p, size_t n) {   // one share message into the app's end (u32 len, type, payload)
    pthread_mutex_lock(&b->wmu); int fd = b->fd;
    if (fd >= 0) { uint8_t h[5]; uint32_t l = (uint32_t)(n + 1); memcpy(h, &l, 4); h[4] = type; size_t o = 0; const uint8_t *src[2] = {h, p}; size_t len[2] = {5, n};
        for (int k = 0; k < 2; k++) for (o = 0; o < len[k];) { ssize_t w = send(fd, src[k] + o, len[k] - o, SL_NOSIG); if (w <= 0) { if (errno == EINTR) continue; break; } o += (size_t)w; } }
    pthread_mutex_unlock(&b->wmu);
}
static void send_small(int to, char kind, const uint8_t *p, size_t n) { uint8_t b[16 + 2048]; if (n > 2048) return; b[0] = 0xD5; b[1] = (uint8_t)kind; b[2] = (uint8_t)to; b[3] = 0; if (n) memcpy(b + 4, p, n); link_out(b, 4 + n); }

// ---------- sender role: the pacer ----------
static void *pacer(void *arg) {
    bridge *b = arg; uint64_t t_next = sl_ns();
    for (;;) {
        pthread_mutex_lock(&b->qmu); while (!b->qh) pthread_cond_wait(&b->qcv, &b->qmu);
        frame *f = b->qh; b->qh = f->next; if (!b->qh) b->qt = NULL; b->qbytes -= f->n; pthread_mutex_unlock(&b->qmu);
        int st = f->n && (f->d[0] & 2) ? 1 : 0; uint8_t flags = f->n ? (uint8_t)(f->d[0] & 3) : 0;
        uint32_t count = (uint32_t)((f->n + SL_PAY - 1) / SL_PAY); if (!count) count = 1; uint32_t fid = b->fid[st]++;
        const char *pe = getenv("DM_SHARE_LINK_PACE_KBPS"); double kb = pe ? atof(pe) : 20000; if (kb < 1000) kb = 1000;
        if (b->kbps) { double own = b->kbps * 2.0; if (own < 1000) own = 1000; if (own < kb) kb = own; }   // (BUG-087) a key frame spreads at twice the video's rate, not at 20 Mbit/s
        double ns_per_byte = 8e6 / kb;
        // (30 Nov, input latency first) only key frames are paced: a delta frame up to DM_SHARE_LINK_BURST_KB (24) goes at once, as one burst (~20 packets), and does not
        // hold back what follows; a key frame (50-150 KB) is still spread at the pace rate so it does not overflow a router's queue
        const char *be = getenv("DM_SHARE_LINK_BURST_KB"); size_t burst = (size_t)(be ? atoi(be) : 24) << 10; int unpaced = !(flags & 1) && f->n <= burst;
        for (uint32_t i = 0; i < count; i++) {
            size_t off = (size_t)i * SL_PAY, n = f->n - off < SL_PAY ? f->n - off : SL_PAY; hpkt pk;
            pk.seq = b->seq++; pk.n = (uint16_t)(SL_HDR + n); uint8_t *p = pk.b;
            p[0] = 0xD5; p[1] = 'V'; p[2] = R_RECV; p[3] = flags; memcpy(p + 4, &pk.seq, 4); memcpy(p + 8, &fid, 4); uint16_t ix = (uint16_t)i, cn = (uint16_t)count; memcpy(p + 12, &ix, 2); memcpy(p + 14, &cn, 2);
            memset(p + 16, 0, 8); { uint32_t ts = (uint32_t)sl_ms() | 1; memcpy(p + 16, &ts, 4); } memcpy(p + SL_HDR, f->d + off, n);   // (BUG-087) when it was sent (0: an older app, or a re-send)
            pthread_mutex_lock(&b->hmu); if (b->hist) b->hist[pk.seq % SL_HIST] = pk; pthread_mutex_unlock(&b->hmu);
            uint64_t t = sl_ns(); if (t_next + 3000000ull < t) t_next = t - 3000000ull;
            if (!unpaced && t_next > t + 500000ull) { struct timespec ts = {0, (long)(t_next - t)}; nanosleep(&ts, NULL); }
            { const char *de = getenv("DM_SHARE_LINK_DROP"); double drop = de ? atof(de) : 0;   // tests: drop this % of first sends (resends always go)
              if (!(drop > 0 && (double)(rand() % 10000) < drop * 100)) link_out(p, pk.n); }
            if (!unpaced) t_next += (uint64_t)(pk.n * ns_per_byte); b->st_pk++;
        }
        free(f);
    }
    return NULL;
}
static void sender_video(bridge *b, const uint8_t *p, size_t n) {   // a VIDEO payload from the app: queue it (latest wins: over ~400 ms queued, deltas wait for a key frame)
    int key = n && (p[0] & 1);
    pthread_mutex_lock(&b->qmu);
    if (!key && b->drop_to_key) { pthread_mutex_unlock(&b->qmu); return; }
    if (key) b->drop_to_key = 0;
    const char *pe = getenv("DM_SHARE_LINK_PACE_KBPS"); double kb = pe ? atof(pe) : 20000; if (b->kbps && b->kbps * 2.0 < kb) kb = b->kbps * 2.0;
    size_t lim = (size_t)(kb * 1000 / 8 * 0.4); if (lim < (128u << 10)) lim = 128u << 10;
    if (!key && b->qbytes + n > lim) { b->drop_to_key = 1; pthread_mutex_unlock(&b->qmu); uint8_t none = 0; (void)none; put_framed(b, MSG_KEYFRAME, NULL, 0); return; }
    frame *f = malloc(sizeof *f + n); if (!f) { pthread_mutex_unlock(&b->qmu); return; } f->next = NULL; f->n = n; memcpy(f->d, p, n);
    if (b->qt) b->qt->next = f; else b->qh = f; b->qt = f; b->qbytes += n; pthread_cond_signal(&b->qcv);
    pthread_mutex_unlock(&b->qmu);
}

// ---------- receiver role: reassembly ----------
static asmb *slot(bridge *b, int st, uint32_t fid) { return &b->a[st][fid % SL_ASM]; }
static void asm_free(asmb *a) { if (a->parts) { for (int i = 0; i < a->count; i++) free(a->parts[i]); free(a->parts); free(a->lens); } memset(a, 0, sizeof *a); }
static void deliver(bridge *b, int st) {   // (amu held) complete frames in order into the app's end
    if (b->next[st] < 0) {   // waiting for a key frame: the oldest complete one
        int64_t best = -1; for (int i = 0; i < SL_ASM; i++) { asmb *a = &b->a[st][i]; if (a->parts && a->key && a->got == a->count && (best < 0 || a->fid < best)) best = a->fid; }
        if (best < 0) return;
        for (int i = 0; i < SL_ASM; i++) { asmb *a = &b->a[st][i]; if (a->parts && (int64_t)a->fid < best) asm_free(a); }
        b->next[st] = best;
    }
    for (;;) {
        asmb *a = slot(b, st, (uint32_t)b->next[st]);
        if (!a->parts || a->fid != (uint32_t)b->next[st] || a->got != a->count) return;
        uint8_t *f = malloc(a->bytes ? a->bytes : 1); size_t o = 0; for (int i = 0; i < a->count; i++) { memcpy(f + o, a->parts[i], a->lens[i]); o += a->lens[i]; }
        asm_free(a); b->next[st]++; b->blocked[st] = b->maxfid[st] >= b->next[st] ? sl_ms() : 0; b->st_frames++; b->key_wait = 300;
        put_framed(b, MSG_VIDEO, f, o); free(f);
    }
}
static void nack(bridge *b, const uint32_t *s, int n) {
    for (int base = 0; base < n; base += 256) { int k = n - base < 256 ? n - base : 256; uint8_t p[4 + 1024]; uint16_t kk = (uint16_t)k, z = 0; memcpy(p, &kk, 2); memcpy(p + 2, &z, 2); memcpy(p + 4, s + base, (size_t)k * 4); send_small(R_SEND, 'N', p, 4 + (size_t)k * 4); b->st_nack += (uint64_t)k; b->r_nack += (uint32_t)k; }
}
static void delay_watch(bridge *b, const uint8_t *p, uint64_t now) {   // (amu held) the two clocks differ by a constant: the smallest difference of the last 10 to 20 s is the empty path
    uint32_t ts; memcpy(&ts, p + 16, 4); if (!ts) return; int32_t d = (int32_t)((uint32_t)now - ts);
    if (!b->d_have) { b->d_have = 1; b->d_base = b->d_prev = d; b->d_t = now; }
    if (now - b->d_t > 10000) { b->d_base = b->d_prev; b->d_prev = d; b->d_t = now; }
    if (d - b->d_prev < 0) b->d_prev = d;
    if (d - b->d_base < 0) b->d_base = d;
    { uint32_t q = (uint32_t)(d - b->d_base); if (!b->d_n || q < b->d_min) b->d_min = q; } b->d_n++;
}
static void loss_watch(bridge *b, uint64_t now, uint32_t miss) {   // (amu held)
    b->w_pk++; b->w_miss += miss; if (now - b->w_t < 500) return;
    b->heavy = b->w_pk + b->w_miss >= 20 && b->w_miss * 10 > (b->w_pk + b->w_miss) * 3; b->w_t = now; b->w_pk = b->w_miss = 0;
}
static void recv_video(bridge *b, const uint8_t *p, size_t n) {
    if (n < SL_HDR) return;
    uint32_t seq, fid; uint16_t ix, cn; memcpy(&seq, p + 4, 4); memcpy(&fid, p + 8, 4); memcpy(&ix, p + 12, 2); memcpy(&cn, p + 14, 2);
    int st = (p[3] & 2) ? 1 : 0, key = p[3] & 1; uint64_t now = sl_ms();
    pthread_mutex_lock(&b->amu); b->st_pk++; b->r_pk++; delay_watch(b, p, now);
    if (b->highest < 0) b->highest = seq;
    else if ((int64_t)seq > b->highest) {
        if ((int64_t)seq > b->highest + 1) { uint32_t ask[512]; int na = 0; int64_t from = b->highest + 1; if ((int64_t)seq - from > 512) from = (int64_t)seq - 512;
            for (int64_t s = from; s < (int64_t)seq; s++) { if (b->nm < SL_MISS) { b->m[b->nm++] = (miss){(uint32_t)s, now, now, 0}; } ask[na++] = (uint32_t)s; }
            loss_watch(b, now, (uint32_t)na); if (!b->heavy) nack(b, ask, na); }
        else loss_watch(b, now, 0);
        b->highest = seq;
    } else { for (int i = 0; i < b->nm; i++) if (b->m[i].seq == seq) { if (!b->m[i].tries && now > b->m[i].born) { uint32_t q = (uint32_t)(now - b->m[i].born); b->rtt = b->rtt ? (b->rtt * 7 + q) / 8 : q; } b->m[i] = b->m[--b->nm]; b->st_rec++; break; }
             if (b->highest - (int64_t)seq > 100000) { b->highest = seq; b->nm = 0; } }   // the sender restarted its counter
    if (cn < 1 || ix >= cn || (b->next[st] >= 0 && (int64_t)fid < b->next[st])) { pthread_mutex_unlock(&b->amu); return; }
    asmb *a = slot(b, st, fid);
    if (!a->parts || a->fid != fid) { asm_free(a); a->parts = calloc(cn, sizeof *a->parts); a->lens = calloc(cn, sizeof *a->lens); if (!a->parts || !a->lens) { asm_free(a); pthread_mutex_unlock(&b->amu); return; }
        a->count = cn; a->fid = fid; a->key = key; a->t0 = now; }
    if ((int64_t)fid > b->maxfid[st]) b->maxfid[st] = fid;
    if (b->next[st] >= 0 && (int64_t)fid > b->next[st] && !b->blocked[st]) b->blocked[st] = now;
    if (a->count == cn && !a->parts[ix]) { size_t m = n - SL_HDR; a->parts[ix] = malloc(m ? m : 1); if (a->parts[ix]) { memcpy(a->parts[ix], p + SL_HDR, m); a->lens[ix] = (uint16_t)m; a->got++; a->bytes += m; } }
    deliver(b, st);
    pthread_mutex_unlock(&b->amu);
}
static void *recv_house(void *arg) {   // re-asks, give-ups, key frame asks, stats
    bridge *b = arg; uint64_t tl = sl_ms();
    for (;;) {
        struct timespec ts = {0, 5000000}; nanosleep(&ts, NULL); uint64_t now = sl_ms();
        pthread_mutex_lock(&b->amu);
        uint32_t ask[256]; int na = 0; uint32_t rt = b->rtt ? b->rtt : 60, again = rt * 5 / 4 + 15, giveup = rt * 5 / 2 + 40; if (again < 40) again = 40; if (giveup < SL_GIVEUP_MS) giveup = SL_GIVEUP_MS; if (giveup > 700) giveup = 700;
        for (int i = 0; i < b->nm;) { miss *m = &b->m[i];
            if (now - m->born > (giveup > 400 ? giveup : 400)) { b->m[i] = b->m[--b->nm]; b->st_lost++; b->r_lost++; continue; }
            if (!b->heavy && m->tries < 3 && now - m->t >= again && na < 256) { m->tries++; m->t = now; ask[na++] = m->seq; }
            i++; }
        if (na) nack(b, ask, na);
        for (int st = 0; st < 2; st++) {
            if (b->next[st] < 0) { if (!b->key_wait) b->key_wait = 300; if (b->maxfid[st] >= 0 && now - b->last_key_ask > b->key_wait) { b->last_key_ask = now; if (b->key_wait < 2400) b->key_wait *= 2; send_small(R_SEND, 'K', NULL, 0); } continue; }
            asmb *a = slot(b, st, (uint32_t)b->next[st]); int have = a->parts && a->fid == (uint32_t)b->next[st];
            if ((b->blocked[st] && now - b->blocked[st] > giveup) || (have && now - a->t0 > giveup * 3)) {
                b->st_skip++; b->r_skip++; b->next[st] = -1; b->blocked[st] = 0; b->last_key_ask = now; send_small(R_SEND, 'K', NULL, 0); deliver(b, st); }
        }
        { static uint64_t tr; if (now - tr >= 250 && b->fd >= 0) { tr = now; uint32_t v[5] = {b->r_pk, b->r_nack, b->r_lost, b->r_skip, b->d_n ? b->d_min + 1 : 0}; b->d_n = 0; b->r_pk = b->r_nack = b->r_lost = b->r_skip = 0; send_small(R_SEND, 'R', (const uint8_t *)v, 20); } }
        if (now - tl >= 5000) { tl = now; LOG("[net] share link (receiving): %llu packets, %llu frames, %llu re-asked, %llu recovered, %llu lost, %llu frames skipped",
            (unsigned long long)b->st_pk, (unsigned long long)b->st_frames, (unsigned long long)b->st_nack, (unsigned long long)b->st_rec, (unsigned long long)b->st_lost, (unsigned long long)b->st_skip);
            b->st_pk = b->st_frames = b->st_nack = b->st_rec = b->st_lost = b->st_skip = 0;
            bridge *s = &g_b[R_SEND]; if (s->fd >= 0 || s->st_pk) { LOG("[net] share link (sending): %llu packets, %llu resent, queue %zu KB", (unsigned long long)s->st_pk, (unsigned long long)s->st_resent, s->qbytes >> 10); s->st_pk = s->st_resent = 0; } }
        pthread_mutex_unlock(&b->amu);
    }
    return NULL;
}

// ---------- the app's end: read its messages ----------
// Opus (phase 2): the platform's encoder (share_apple.m: AudioToolbox); a platform without one keeps this weak default and sends raw PCM. DM_SHARE_OPUS=0: raw PCM
__attribute__((weak)) int dm_share_opus_encode(const int16_t *pcm, int frames, uint8_t *out, int cap) { (void)pcm; (void)frames; (void)out; (void)cap; return -1; }
static int opus_on(void) { const char *e = getenv("DM_SHARE_OPUS"); return !e || !*e || atoi(e) > 0; }
typedef struct { bridge *b; int fd; uint64_t gen; } rd_arg;
static void *app_reader(void *arg) {
    rd_arg ra = *(rd_arg *)arg; free(arg); bridge *b = ra.b; uint8_t *buf = malloc(4 << 20); size_t cap = 4 << 20;
    for (;;) {
        uint32_t len; size_t o = 0; int bad = 0;
        while (o < 4) { ssize_t r = recv(ra.fd, (uint8_t *)&len + o, 4 - o, 0); if (r <= 0) { if (r < 0 && errno == EINTR) continue; bad = 1; break; } o += (size_t)r; }
        if (bad || len < 1 || len > cap) break;
        for (o = 0; o < len;) { ssize_t r = recv(ra.fd, buf + o, len - o, 0); if (r <= 0) { if (r < 0 && errno == EINTR) continue; bad = 1; break; } o += (size_t)r; }
        if (bad) break;
        uint8_t type = buf[0];
        if (b->role == R_SEND && type == MSG_VIDEO) sender_video(b, buf + 1, len - 1);
        else if (type == 0x03 && getenv("DM_NET_LAN") && !dm_link_partner_lite()) { }   // AUDIO: in online play each app plays its own game's sound; online GameShare carries it (phase 2: compressed)
        else if (type == 0x03 && b->role == R_SEND && len == 1 + 8 + 480 * 4 && opus_on()) {   // online GameShare: 10 ms of PCM -> one Opus packet (AUDIO_OPUS 0x07: u64 pts, the packet)
            uint8_t m[1 + 8 + 1400]; int k = dm_share_opus_encode((const int16_t *)(buf + 9), 480, m + 9, 1400);
            if (k > 0) { m[0] = 0x07; memcpy(m + 1, buf + 1, 8); send_small(R_RECV, 'C', m, (size_t)(9 + k)); }
            else if (k < 0) send_small(R_RECV, 'C', buf, len);   // (no encoder here: raw PCM as before)
        }
        else if (len <= 2048) send_small(b->role == R_SEND ? R_RECV : R_SEND, 'C', buf, len);   // (control: one packet; larger messages do not exist here)
    }
    free(buf);
    pthread_mutex_lock(&b->wmu); if (b->gen == ra.gen && b->fd >= 0) { close(b->fd); b->fd = -1; } pthread_mutex_unlock(&b->wmu);
    LOG("[net] share link: the %s side closed", b->role == R_SEND ? "sending" : "receiving");
    return NULL;
}
// The app's end of a new pair for role 1 (this app SENDS its picture) or 0 (it RECEIVES the other's); -1 when the link is down. The app closes it when done.
int share_link_open(int role) {
    pthread_once(&g_once, sl_init); if (role != R_SEND) role = R_RECV; bridge *b = &g_b[role];
    if (!dm_link_up()) return -1;
    int sv[2]; if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv)) return -1;
    int sb = 8 << 20; for (int k = 0; k < 2; k++) { setsockopt(sv[k], SOL_SOCKET, SO_SNDBUF, &sb, sizeof sb); setsockopt(sv[k], SOL_SOCKET, SO_RCVBUF, &sb, sizeof sb); }
#ifdef SO_NOSIGPIPE
    int one = 1; setsockopt(sv[0], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one); setsockopt(sv[1], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
    pthread_mutex_lock(&b->wmu); if (b->fd >= 0) { shutdown(b->fd, SHUT_RDWR); close(b->fd); } b->fd = sv[0]; uint64_t gen = ++b->gen; { const char *e = getenv("DM_SHARE_KBPS"); b->kbps_max = e && atoi(e) >= 500 ? atoi(e) : 12000; b->kbps = b->kbps_max < 3000 ? b->kbps_max : 3000; }   // every link starts at 3 Mbit/s (BUG-087: the second one began at the ceiling)
    b->calm = 0; pthread_mutex_unlock(&b->wmu);
    static int started[2]; pthread_t t;
    if (!started[role]) { started[role] = 1; if (role == R_SEND) { pthread_create(&t, NULL, pacer, b); pthread_detach(t); } else { pthread_create(&t, NULL, recv_house, b); pthread_detach(t); } }
    if (role == R_RECV) { pthread_mutex_lock(&b->amu); for (int s = 0; s < 2; s++) { for (int i = 0; i < SL_ASM; i++) asm_free(&b->a[s][i]); b->next[s] = -1; b->maxfid[s] = -1; b->blocked[s] = 0; } b->highest = -1; b->nm = 0; b->d_have = 0; b->d_n = 0; b->heavy = 0; b->w_pk = b->w_miss = 0; b->key_wait = 300; pthread_mutex_unlock(&b->amu); }
    rd_arg *ra = malloc(sizeof *ra); ra->b = b; ra->fd = sv[0]; ra->gen = gen; pthread_create(&t, NULL, app_reader, ra); pthread_detach(t);
    if (role == R_SEND) { char j[40]; int jn = snprintf(j, sizeof j, "{\"kbps\":%d}", b->kbps); put_framed(b, 0x14, (const uint8_t *)j, (size_t)jn); }   // (BUG-087) the encoder starts at the link's rate too, not at the ceiling
    LOG("[net] share link: %s through the online link (no other connection)", role == R_SEND ? "this app's picture goes" : "the other player's picture comes");
    return sv[1];
}
// G1 (adaptive rate over the link): the receiver's reports (packets, re-asked, lost, frames skipped every 250 ms) and the pacer's backlog decide, once a second,
// the bit rate asked of the share code (a SETTINGS {"kbps": N} message into its end): heavy loss (> 8 % re-asked), any lost packet / skipped frame or > 150 ms
// queued → -30 %; 3 calm seconds (< 2 % re-asked, < 30 ms queued) → +15 %, up to DM_SHARE_KBPS (floor DM_SHARE_KBPS_MIN, 800). DM_SHARE_LINK_ADAPT=0: off
// (27 Dec, BUG-087) how long the quickest packet of 250 ms may be under way beyond the best: real 4G stands at about 55 ms (median of the user's session) without being full, so 40 / 20 lowered the rate for nothing;
// 90 / 45 gave longer pauses and more delay on a simulated 3 Mbit/s line (t_share_weak.c)
#ifndef RATE_FULL_MS
#define RATE_FULL_MS 60
#define RATE_CALM_MS 30
#endif
int dm_share_partner_large(void) __attribute__((weak)), dm_link_partner_lite(void) __attribute__((weak));
#define RATE_SMALL_KBPS 2000   // the partner shows this video only as its small picture (at most 480 lines): more only fills a slow line (user's 4G: round trip 484 ms at 2.5 Mbit/s and up, else 252 to 300)
static void rate_feedback(bridge *b, const uint32_t v[5]) {
    const char *ad = getenv("DM_SHARE_LINK_ADAPT"); if (ad && !atoi(ad)) return;
    static uint64_t tl; uint64_t now = sl_ms();
    b->r_pk += v[0]; b->r_nack += v[1]; b->r_lost += v[2]; b->r_skip += v[3]; if (v[4]) { b->r_delay += v[4]; b->r_reps++; }
    if (!b->kbps_max) { const char *e = getenv("DM_SHARE_KBPS"); b->kbps_max = e && atoi(e) >= 500 ? atoi(e) : 12000; /* (22 Dec) ceiling 12 Mbit/s (room for 60 fps later); the start stays 3 Mbit/s and the adaptation climbs only on a clean link */ b->kbps = b->kbps_max < 3000 ? b->kbps_max : 3000; }
    else { const char *e = getenv("DM_SHARE_KBPS"); int m = e && atoi(e) >= 500 ? atoi(e) : 0; if (m && m != b->kbps_max) { b->kbps_max = m; if (b->kbps > m) b->kbps = m; } }   // (13 Dec, BUG-035) the ceiling live (DM_CTL env): was read once, so a raised rate fell back
    if (now - tl < 1000) return; tl = now;
    const char *pe = getenv("DM_SHARE_LINK_PACE_KBPS"); double kb = pe ? atof(pe) : 20000; double qms = b->qbytes / (kb * 125.0) * 1000;
    double lossr = b->r_pk ? (double)b->r_nack / b->r_pk : 0; int k = b->kbps;
    const char *mn = getenv("DM_SHARE_KBPS_MIN"); int kmin = mn ? atoi(mn) : 400;   // (BUG-087: was 800)
    // (27 Dec, BUG-087) a radio link loses a packet now and then at any rate: only real loss (over 5 % gone for good, over 12 % re-asked) or a backlog is a full link. One lost packet took 30 % off, down to the floor
    double gone = b->r_pk + b->r_lost ? (double)b->r_lost / (b->r_pk + b->r_lost) : 0;
    int timed = b->r_reps > 0; if (timed) b->r_delay /= b->r_reps;   // the partner reports the way's delay: that tells a full link; loss alone only when it is heavy
    if (lossr > (timed ? 0.3 : 0.12) || gone > (timed ? 0.12 : 0.05) || qms > 150) { k = k * 7 / 10; if (k < kmin) k = kmin; b->calm = 0; }
    else if (b->r_delay > RATE_FULL_MS) { k = k * (b->r_delay > 2 * RATE_FULL_MS ? 7 : 8) / 10; if (k < kmin) k = kmin; b->calm = 0; }   // the queue in the way fills up: less before anything is lost, and the game's packets stay quick
    else if (lossr < (timed ? 0.2 : 0.05) && qms < 30 && b->r_delay < RATE_CALM_MS) { if (++b->calm >= (k < 2000 ? 2 : 3)) { k = k * (k < 2000 ? 130 : 115) / 100; if (k > b->kbps_max) k = b->kbps_max; b->calm = 0; } }
    else b->calm = 0;
#if defined(__APPLE__) && TARGET_OS_IPHONE
    if (k > 6000) k = 6000;   // (27 Dec) 720p needs no more, and a phone's uplink that is filled up to 16 Mbit/s breaks down to nothing afterwards
#endif
    if (dm_share_partner_large && !dm_share_partner_large() && !(dm_link_partner_lite && dm_link_partner_lite()) && k > RATE_SMALL_KBPS) k = RATE_SMALL_KBPS;
    if (k != b->kbps) { b->kbps = k; char j[40]; int jn = snprintf(j, sizeof j, "{\"kbps\":%d}", k); put_framed(b, 0x14, (const uint8_t *)j, (size_t)jn);
        LOG("[net] share link: bit rate %d kbit/s (re-asked %.1f %%, lost %u, skipped %u, queued %.0f ms, way +%u ms)", k, lossr * 100, b->r_lost, b->r_skip, qms, b->r_delay ? b->r_delay - 1 : 0); }
    b->r_delay = b->r_reps = 0;
    b->r_pk = b->r_nack = b->r_lost = b->r_skip = 0;
}
// ldn_link.c: an authenticated packet whose first byte is 0xD5
void dm_share_link_recv(const uint8_t *p, size_t n) {
    if (n < 4) return; pthread_once(&g_once, sl_init);
    int to = p[2] == R_SEND ? R_SEND : R_RECV; bridge *b = &g_b[to];
    switch (p[1]) {
    case 'V': if (to == R_RECV && b->fd >= 0) recv_video(b, p, n); break;
    case 'C': if (b->fd >= 0 && n >= 5) put_framed(b, p[4], p + 5, n - 5); break;
    case 'K': if (to == R_SEND && b->fd >= 0) { pthread_mutex_lock(&b->qmu); b->drop_to_key = 0; pthread_mutex_unlock(&b->qmu); put_framed(b, MSG_KEYFRAME, NULL, 0); } break;
    case 'N': if (to == R_SEND && n >= 8) { uint16_t k; memcpy(&k, p + 4, 2); if (8 + (size_t)k * 4 > n) k = (uint16_t)((n - 8) / 4);
        for (int i = 0; i < k; i++) { uint32_t s; memcpy(&s, p + 8 + i * 4, 4); hpkt pk; int ok = 0;
            pthread_mutex_lock(&b->hmu); if (b->hist) { pk = b->hist[s % SL_HIST]; ok = pk.seq == s && pk.n; } pthread_mutex_unlock(&b->hmu);
            if (!ok) continue;
            { uint64_t t = sl_ns(); double rate = (b->kbps ? b->kbps : 3000) * 125.0 / 4, cap = rate / 2 > 24000 ? rate / 2 : 24000;   // bytes a second; at most half a second saved up
              b->rs_tok = b->rs_t ? b->rs_tok + (double)(t - b->rs_t) / 1e9 * rate : cap; if (b->rs_tok > cap) b->rs_tok = cap; b->rs_t = t; if (b->rs_tok < pk.n) { b->st_held++; continue; } b->rs_tok -= pk.n; }
            memset(pk.b + 16, 0, 4); link_out(pk.b, pk.n); b->st_resent++; } } break;
    case 'R': if (to == R_SEND && b->fd >= 0 && n >= 20) { uint32_t v[5] = {0}; memcpy(v, p + 4, n >= 24 ? 20 : 16); rate_feedback(b, v); } break;
    default: break;
    }
}
