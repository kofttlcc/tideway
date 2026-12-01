#ifndef XILIU_SOCKET_OWNER_H
#define XILIU_SOCKET_OWNER_H
#include <stdint.h>
#include <sys/types.h>
typedef struct { int udp, ipv6, destination; uint16_t local_port, remote_port; unsigned char local[16], remote[16]; uint64_t budget_ns; } xiliu_socket_query;
typedef struct {
    int32_t pid;
    int32_t fd;
    int32_t family;
    uint8_t udp;
    uint8_t vflag;
    uint16_t local_port;
    uint16_t remote_port;
    uint8_t local4[4];
    uint8_t remote4[4];
    uint8_t local6[16];
    uint8_t remote6[16];
    uint64_t socket_object;
    uint64_t socket_generation;
} xiliu_socket_entry;
// Same-effective-user, non-root observation only. No credential/authentication use.
int xiliu_socket_owner(const xiliu_socket_query *query, char path[4096], uint32_t *uid);
int xiliu_socket_inventory(uint64_t budget_ns, xiliu_socket_entry **out_entries, int *out_count, pid_t **out_pids, int *out_pid_count);
int xiliu_scan_extra_pids(uint64_t budget_ns, const pid_t *known_pids, int known_count, xiliu_socket_entry **out_entries, int *out_count, pid_t **out_all_pids, int *out_all_pid_count, int *out_had_new_pids);
void xiliu_free_inventory(xiliu_socket_entry *entries, pid_t *pids);
int xiliu_verify_socket_owner(const xiliu_socket_query *query, int32_t pid, int32_t fd, uint64_t socket_object, uint64_t socket_generation, char path[4096], uint32_t *uid);
#endif
