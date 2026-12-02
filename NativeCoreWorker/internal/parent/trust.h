#ifndef XILIU_NATIVE_PARENT_TRUST_H
#define XILIU_NATIVE_PARENT_TRUST_H
#include <stdint.h>
char *xiliu_parent_proof(int fd, const char *worker, const char *team, int *error);
char *xiliu_broker_self(int *error);
char *xiliu_broker_resource(int fd, int *error);
int xiliu_broker_verify_utun_fast(
    int fd,
    uint64_t expected_dev,
    uint64_t expected_ino,
    uint32_t expected_mode,
    uint64_t expected_object,
    uint32_t expected_control_id,
    uint32_t expected_unit
);
int xiliu_parent_peer_matches(
    int fd,
    int expected_pid,
    uint32_t expected_uid,
    uint32_t expected_exec_version,
    uint64_t expected_start_sec,
    uint64_t expected_start_usec,
    const char *expected_boot_id,
    int require_ppid
);
void xiliu_parent_free(void *value);
#endif
