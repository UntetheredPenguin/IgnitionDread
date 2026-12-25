// No game runs in this app, so there is no virtual network of a game: its messages over the link are dropped
#include "hle.h"
void dm_ldn_link_recv(const uint8_t *p, size_t n) { (void)p; (void)n; }
void dm_ldn_link_up(void) { LOG("link up"); }
void dm_ldn_link_lost(void) { LOG("link lost"); }
