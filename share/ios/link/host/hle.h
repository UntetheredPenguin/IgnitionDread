// ExoLink for iPhone / iPad: the stand-in for the game host's hle.h. ldn_link.c, ldn_rendezvous.c and hle_sharelink.c need only a log from it
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdio.h>
#define LOG(...) do { fprintf(stderr, "[link] " __VA_ARGS__); fputc('\n', stderr); } while (0)
// The partner's pause stops this app's own game: there is none here
enum { DM_CLOCK_PEER_PAUSE = 0 };
static inline void guest_clock_freeze_for(int why, int on) { (void)why; (void)on; }
static inline void dm_audren_pause(int on) { (void)on; }
static inline void dm_audio_pause(int on) { (void)on; }
