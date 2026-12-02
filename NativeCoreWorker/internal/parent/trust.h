#ifndef TIDEWAY_NATIVE_PARENT_TRUST_H
#define TIDEWAY_NATIVE_PARENT_TRUST_H
#include <stdint.h>
char *tideway_parent_proof(int fd, const char *worker, const char *team, int *error);
char *tideway_broker_self(int *error);
char *tideway_broker_resource(int fd, int *error);
int tideway_broker_verify_utun_fast(
    int fd,
    uint64_t expected_dev,
    uint64_t expected_ino,
    uint32_t expected_mode,
    uint64_t expected_object,
    uint32_t expected_control_id,
    uint32_t expected_unit
);
int tideway_parent_peer_matches(
    int fd,
    int expected_pid,
    uint32_t expected_uid,
    uint32_t expected_exec_version,
    uint64_t expected_start_sec,
    uint64_t expected_start_usec,
    const char *expected_boot_id,
    int require_ppid
);
void tideway_parent_free(void *value);
#endif
