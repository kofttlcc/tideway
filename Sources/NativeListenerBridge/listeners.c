#include "NativeListenerBridge.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/socket.h>
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int within(uint64_t deadline, int *error) {
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!now || now >= deadline) { *error = ETIMEDOUT; return -1; }
    return 0;
}
static int value_for_fd(int32_t pid, int fd, XNObservedTCPSocket *value, int *error) {
    struct socket_fdinfo info = {0};
    errno = 0;
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != sizeof(info)) {
        *error = errno ? errno : EAGAIN; return -1;
    }
    const struct socket_info *socket = &info.psi;
    const struct tcp_sockinfo *tcp = &socket->soi_proto.pri_tcp;
    const struct in_sockinfo *ip = &tcp->tcpsi_ini;
    if (socket->soi_kind != SOCKINFO_TCP || socket->soi_type != SOCK_STREAM || socket->soi_protocol != IPPROTO_TCP ||
        (socket->soi_family != AF_INET && socket->soi_family != AF_INET6) ||
        (tcp->tcpsi_state != TSI_S_LISTEN && tcp->tcpsi_state != TSI_S_ESTABLISHED) ||
        !ip->insi_gencnt || !socket->soi_so) { *error = ENOENT; return -1; }
    memset(value, 0, sizeof(*value));
    value->fd = fd; value->family = socket->soi_family; value->state = tcp->tcpsi_state;
    value->ip_flags = ip->insi_vflag; value->generation = ip->insi_gencnt; value->socket_identity = socket->soi_so;
    value->local_port = ntohs((uint16_t)ip->insi_lport); value->remote_port = ntohs((uint16_t)ip->insi_fport);
    if (ip->insi_vflag == INI_IPV4) {
        value->family = AF_INET;
        if (!inet_ntop(AF_INET, &ip->insi_laddr.ina_46.i46a_addr4, value->local_address, sizeof(value->local_address)) ||
            !inet_ntop(AF_INET, &ip->insi_faddr.ina_46.i46a_addr4, value->remote_address, sizeof(value->remote_address))) { *error = EINVAL; return -1; }
    } else if (ip->insi_vflag & INI_IPV6) {
        struct in6_addr local = ip->insi_laddr.ina_6, remote = ip->insi_faddr.ina_6;
        int local_scoped = IN6_IS_ADDR_LINKLOCAL(&local), remote_scoped = IN6_IS_ADDR_LINKLOCAL(&remote);
        if (local_scoped || remote_scoped) {
            value->interface_index = ip->insi_v6.in6_ifindex;
            if (!value->interface_index) { *error = ENOTSUP; return -1; }
            /* Darwin may retain the zone in the second 16-bit word. Export a
             * canonical address plus the explicit interface, on both ends. */
            if (local_scoped) local.s6_addr[2] = local.s6_addr[3] = 0;
            if (remote_scoped) remote.s6_addr[2] = remote.s6_addr[3] = 0;
        }
        if (!inet_ntop(AF_INET6, &local, value->local_address, sizeof(value->local_address)) ||
            !inet_ntop(AF_INET6, &remote, value->remote_address, sizeof(value->remote_address))) { *error = EINVAL; return -1; }
        if (local_scoped) {
            size_t n = strlen(value->local_address);
            snprintf(value->local_address + n, sizeof(value->local_address) - n, "%%%u", value->interface_index);
        }
        if (remote_scoped) {
            size_t n = strlen(value->remote_address);
            snprintf(value->remote_address + n, sizeof(value->remote_address) - n, "%%%u", value->interface_index);
        }
    } else { *error = ENOTSUP; return -1; }
    if (!value->local_port || (value->state == TSI_S_LISTEN && value->remote_port)) { *error = ENOENT; return -1; }
    return 0;
}
int xn_owned_tcp_recheck(int32_t pid, uint64_t deadline, const XNObservedTCPSocket *expected, int *error) {
    *error = 0;
    if (pid <= 0 || !expected || expected->fd < 0 || !expected->generation || !expected->socket_identity) { *error = EINVAL; return -1; }
    if (within(deadline, error)) return -1;
    XNObservedTCPSocket current;
    if (value_for_fd(pid, expected->fd, &current, error)) return -1;
    if (memcmp(expected, &current, sizeof(current))) { *error = ESTALE; return -1; }
    return within(deadline, error);
}
int xn_owned_tcp_inventory(int32_t pid, uint64_t deadline, XNObservedTCPSocket *values, uint32_t capacity, uint32_t *count, int *error) {
    *error = 0; *count = 0;
    if (pid <= 0 || !values || !capacity || capacity > 8192) { *error = EINVAL; return -1; }
    if (within(deadline, error)) return -1;
    const size_t fd_capacity = 8193;
    struct proc_fdinfo *fds = calloc(fd_capacity, sizeof(*fds));
    if (!fds) { *error = ENOMEM; return -1; }
    errno = 0;
    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, (int)(fd_capacity * sizeof(*fds)));
    if (bytes < 0 || bytes % (int)sizeof(*fds) || (size_t)bytes >= fd_capacity * sizeof(*fds)) {
        *error = bytes < 0 ? (errno ? errno : EIO) : EOVERFLOW; free(fds); return -1;
    }
    for (size_t i = 0; i < (size_t)bytes / sizeof(*fds); i++) {
        if (within(deadline, error)) { free(fds); return -1; }
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        XNObservedTCPSocket value;
        int transient = 0;
        if (value_for_fd(pid, fds[i].proc_fd, &value, &transient)) continue;
        if (*count == capacity) { *error = EOVERFLOW; free(fds); return -1; }
        values[(*count)++] = value;
    }
    free(fds);
    /* Every returned item must survive a complete FD/socket/generation reread.
     * A changing inventory fails rather than silently returning a prefix. */
    for (uint32_t i = 0; i < *count; i++) {
        int transient = 0;
        if (xn_owned_tcp_recheck(pid, deadline, &values[i], &transient)) {
            if (values[i].state == TSI_S_LISTEN || transient == ETIMEDOUT) { *error = transient; return -1; }
            /* An unrelated accepted connection may naturally close. It is not
             * evidence for a peer; the selected peer gets its own reread. */
            values[i].state = 0;
        }
    }
    return within(deadline, error);
}
