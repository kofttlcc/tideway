#ifndef TIDEWAY_B1B_NATIVE_DARWIN_H
#define TIDEWAY_B1B_NATIVE_DARWIN_H
#include <stdint.h>
#include <sys/types.h>
typedef struct {
    uint32_t pid, uid, gid, execution_version;
    uint64_t start_seconds, start_microseconds, socket_generation, socket_object;
    int fd;
    char path[4096];
} XP2Owner;
typedef struct {
    int uid, gid, group_count;
    int groups[1024];
    char username[256], home[4096], shell[4096];
} XP2User;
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
} XP3SocketEntry;
char *xp2_system_facts(int *error);
char *xp2_path_facts(int *error);
int xp2_self_owner(int protocol, const char *source, int source_port,
                   const char *destination, int destination_port, XP2Owner *owner);
int xp3_connection_owner(int protocol,const char *source,int sport,const char *destination,int dport,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner);
int xp3_socket_inventory(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,XP3SocketEntry **out_entries,int *out_count,pid_t **out_pids,int *out_pid_count,int *out_stage);
int xp3_scan_extra_pids(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,const pid_t *known_pids,int known_count,XP3SocketEntry **out_entries,int *out_count,pid_t **out_all_pids,int *out_all_pid_count,int *out_had_new_pids,int *out_stage);
void xp3_free_inventory(XP3SocketEntry *entries,pid_t *pids);
int xp3_verify_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner);
int xp3_verify_socket_owner_cached(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,uint64_t cached_start_sec,uint64_t cached_start_usec,uint32_t cached_pidversion,int *out_path_cache_hit,XP2Owner *owner);
int xp3_verify_pid_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t candidate_pid,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,uint64_t cached_start_sec,uint64_t cached_start_usec,uint32_t cached_pidversion,int *out_path_cache_hit,XP2Owner *owner);
int xp2_user(const char *username, XP2User *user);
int xp3_notification_submit(const char *payload);
int xp3_notification_cancel(const char *identifier);
void xp2_free(void *value);
#endif
