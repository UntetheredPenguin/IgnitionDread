# dht

Juliusz Chroboczek's BitTorrent DHT (mainline, BEP 5), from https://github.com/jech/dht (commit 560f7c1), MIT licence (`LICENCE`).

Used by the online play's meeting point (`dm/host/ldn_rendezvous.c`, compiled through `dm/host/dht_unit.c`): two apps that know the same room code announce themselves under a key derived from the code's public part and find each other's address.

Local changes (marked `nxnative` in `dht.c`):
- announces carry `implied_port=1`, so the other side sees the address and port the announce came from (the NAT's mapping of the link's own socket), which is the address it then sends to;
- `DHT_SEARCH_RETRANSMIT` is 2 seconds instead of 10: two apps find each other in about 13 s instead of 43 s (measured with a local node).
- `dht_allow_loopback`: loopback nodes accepted, for tests with a local bootstrap node on one machine (off by default).
