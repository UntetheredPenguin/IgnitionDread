// Offline BSD descriptors: local UDP and EventFd share the service's small fd namespace.
#pragma once
#include <stdint.h>
int lan_sk_socket(int family, int type, int protocol);
int lan_sk_bind(int fd, const void *addr, unsigned size);
int lan_sk_connect(int fd, const void *addr, unsigned size);
int lan_sk_close(int fd);
int lan_sk_shutdown(int fd, int how);
int lan_sk_name(int fd, void *addr, unsigned *size, int peer);
int lan_sk_getopt(int fd, int level, int option, void *value, unsigned *size);
int lan_sk_setopt(int fd, int level, int option, const void *value, unsigned size);
int lan_sk_fcntl(int fd, int command, int value);
long lan_sk_recvfrom(int fd, void *data, unsigned long size, int flags, void *addr, unsigned *addr_size);
long lan_sk_sendto(int fd, const void *data, unsigned long size, int flags, const void *addr, unsigned addr_size);
long lan_sk_read(int fd, void *data, unsigned long size);
long lan_sk_write(int fd, const void *data, unsigned long size);
int lan_sk_poll(void *fds, uint64_t count, int milliseconds);
int lan_sk_select(int nfds, uint64_t *read, uint64_t *write, uint64_t *except, const int64_t *timeout);
int lan_sk_errno(void);
int dm_net_lan(void);   // DM_NET_LAN=1: online play over the virtual local wireless network (hle_net.c)
// The virtual local-wireless network (hle_ldnnet.c, DM_NET_LAN): addresses 169.254.0.0/16 and broadcast; datagrams for it leave through dm_ldn_forward, arrivals come in through lan_sk_inject
int dm_ldn_is_virtual(uint32_t addr);
uint32_t dm_ldn_my_ip(void);
void dm_ldn_forward(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport, const void *data, size_t n);
void lan_sk_inject(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport, const void *data, size_t n);
void dm_ldn_send_invite(const void *data, size_t n);           // the host game's invitation (join data) to the other app
int dm_ldn_pop_invite(void *buf, size_t n, size_t *got);        // 1 with the other app's invitation, once
int dm_net_gai(const char *host, const char *serv, const void *hints, void **res);   // DM_NET_LAN address lookups (no names)
void dm_net_freeai(void *ai);
int lan_sk_efd_create(uint64_t v, int flags);   // hle_netlan.c (DM_NET_LAN): EventFd in the same namespace as the local UDP sockets
int lan_sk_efd_read(int fd, uint64_t *out);
int lan_sk_efd_write(int fd, uint64_t v);
