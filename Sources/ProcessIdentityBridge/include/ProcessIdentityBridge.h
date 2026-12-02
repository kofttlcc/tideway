#ifndef TIDEWAY_PROCESS_IDENTITY_BRIDGE_H
#define TIDEWAY_PROCESS_IDENTITY_BRIDGE_H
#include <stdint.h>
typedef struct XPProcessHandle XPProcessHandle;
typedef struct {
    int32_t pid;
    uint32_t uid,euid,gid,egid,execution_version;
    uint64_t start_seconds,start_microseconds;
    unsigned char audit_token[32];
    char executable_path[4096];
} XPProcessSnapshot;
XPProcessHandle *xp_process_open(int32_t pid,XPProcessSnapshot *snapshot,int *posix_error,int *mach_error);
int xp_process_recheck(XPProcessHandle *handle,int *posix_error,int *mach_error);
typedef struct {
    uint16_t port;
    uint8_t ipv6;
    uint8_t udp;
} XPLoopbackListener;
/* Read-only, bounded FD inventory. Exact loopback binds only. No claim of
 * exclusive ownership or continued readiness after this observation returns. */
int xp_process_check_listeners(XPProcessHandle *handle,const XPLoopbackListener *listeners,uint32_t count,uint64_t deadline_nanoseconds,int *posix_error,int *mach_error);
void xp_process_close(XPProcessHandle *handle);
#endif
