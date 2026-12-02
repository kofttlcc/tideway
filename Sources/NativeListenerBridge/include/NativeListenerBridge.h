#ifndef TIDEWAY_NATIVE_LISTENER_BRIDGE_H
#define TIDEWAY_NATIVE_LISTENER_BRIDGE_H
#include <stdint.h>
/* Private target. Caller holds an unreaped owned child and revalidates its
 * existing audit/code execution observation both before and after each call. */
typedef struct {
    int32_t fd;
    uint32_t family, state, ip_flags, interface_index;
    uint16_t local_port, remote_port;
    uint64_t generation, socket_identity;
    char local_address[80], remote_address[80];
} XNObservedTCPSocket;
int xn_owned_tcp_inventory(int32_t pid, uint64_t deadline, XNObservedTCPSocket *values, uint32_t capacity, uint32_t *count, int *posix_error);
int xn_owned_tcp_recheck(int32_t pid, uint64_t deadline, const XNObservedTCPSocket *expected, int *posix_error);
#endif
