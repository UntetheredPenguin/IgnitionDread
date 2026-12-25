// The lite app's stand-in for the host's hle.h: what ldn_link.c / ldn_rendezvous.c / hle_sharelink.c need (logging) — online GameShare, 30 Nov 2026
#pragma once
#include <android/log.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "sharelink", __VA_ARGS__)
#include <string.h>
#include <errno.h>
#include <stdio.h>
