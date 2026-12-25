// The state of the online partner pause (ldn_link.c, message 0xC3; BUG-031): no I/O, the caller holds the link's lock. Tested by tests/t_link_pause.c
#pragma once
#include <stdlib.h>
#include <string.h>
#define PAUSE_HOLD_S 120
typedef struct { int self_on, self_id; double self_t, self_back_t, self_tx_t; int peer_on, peer_id, peer_done_id, peer_hold; double peer_t; int gave_up_id, self_ended_id; double gave_up_t; } pause_t;   // gave_up_id: the pause this side stopped waiting for
enum { PAUSE_NONE, PAUSE_BEGIN, PAUSE_BACK, PAUSE_GAVE_UP, PAUSE_TELL_ENDED, PAUSE_ENDED };
static int pause_parse(pause_t *p, const char *t, size_t n, double now) {   // a 0xC3 message; the change it makes
    char b[96]; if (n >= sizeof b) n = sizeof b - 1; memcpy(b, t, n); b[n] = 0;
    int id = -1, on = -1, hold = PAUSE_HOLD_S, ended = 0;
    for (char *q = strtok(b, " "); q; q = strtok(NULL, " ")) {
        if (!strncmp(q, "id=", 3)) id = atoi(q + 3); else if (!strncmp(q, "paused=", 7)) on = atoi(q + 7) > 0; else if (!strncmp(q, "hold=", 5)) hold = atoi(q + 5); else if (!strncmp(q, "ended=", 6)) ended = atoi(q + 6) > 0;
    }
    if (ended && id > 0) { if (id != p->self_id || id == p->self_ended_id) return PAUSE_NONE; p->self_ended_id = id; return PAUSE_ENDED; }   // the partner no longer waited for this app
    if (id > 0 && on >= 0 && id == p->gave_up_id) return PAUSE_TELL_ENDED;
    if (id <= 0 || on < 0 || id <= p->peer_done_id) return PAUSE_NONE;
    if (on) {
        if (p->peer_on) { p->peer_id = id; return PAUSE_NONE; }
        p->peer_on = 1; p->peer_id = id; p->peer_t = now; p->peer_hold = hold < 5 ? 5 : hold > 600 ? 600 : hold; return PAUSE_BEGIN;
    }
    p->peer_done_id = id; if (!p->peer_on) return PAUSE_NONE;
    p->peer_on = 0; return PAUSE_BACK;
}
static int pause_tick(pause_t *p, double now, int stop) {   // the waiting side's end without the partner
    if (!p->peer_on || (!stop && now - p->peer_t < p->peer_hold)) return PAUSE_NONE;
    p->peer_on = 0; p->peer_done_id = p->gave_up_id = p->peer_id; p->gave_up_t = now; return PAUSE_GAVE_UP;
}
