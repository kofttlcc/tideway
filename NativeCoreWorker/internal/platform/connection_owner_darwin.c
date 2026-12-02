//go:build darwin && cgo

#include "native_darwin.h"
typedef struct { int udp, ipv6, destination; uint16_t local_port, remote_port; unsigned char local[16], remote[16]; uint64_t budget_ns; uint32_t principal_uid; int root_authorized; } tideway_socket_query;
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/proc.h>
#include <sys/socket.h>
#include <arpa/inet.h>
#include <mach/mach.h>
#include <bsm/libbsm.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define MAX_PIDS 4096
#define MAX_FDS 8192
#define MAX_PID_FDS 65536
#define MAX_TOTAL_FDS 262144
#define SCAN_NS 250000000ULL
static int expired(uint64_t deadline) { uint64_t now=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);return !now || now>=deadline; }
static int order_pid(const void *a,const void *b) { pid_t x=*(const pid_t *)a,y=*(const pid_t *)b;return (x>y)-(x<y); }
static int inventory(pid_t *pids,uid_t uid) {
    int bytes=proc_listpids(PROC_UID_ONLY,uid,pids,(MAX_PIDS+1)*sizeof(*pids));
    if(bytes<=0 || bytes%(int)sizeof(*pids) || bytes>=(MAX_PIDS+1)*(int)sizeof(*pids))return -1;
    int count=bytes/(int)sizeof(*pids);qsort(pids,count,sizeof(*pids),order_pid);
    for(int i=0;i<count;i++)if(pids[i]<=0 || (i && pids[i]==pids[i-1]))return -1;
    return count;
}
static const struct in_sockinfo *match(const struct socket_info *s,const tideway_socket_query *q) {
    const struct in_sockinfo *ip;
    // Allow AF_INET6 dual-stack sockets (IPV6_V6ONLY=0) for IPv4 queries; insi_vflag confirms active IPv4 tuple.
    if(q->ipv6 ? (s->soi_family!=AF_INET6) : (s->soi_family!=AF_INET && s->soi_family!=AF_INET6))return NULL;
    if(q->udp) {if(s->soi_kind!=SOCKINFO_IN || s->soi_type!=SOCK_DGRAM || s->soi_protocol!=IPPROTO_UDP)return NULL;ip=&s->soi_proto.pri_in;}
    else {
        if(s->soi_kind!=SOCKINFO_TCP || s->soi_type!=SOCK_STREAM || s->soi_protocol!=IPPROTO_TCP)return NULL;
        int st=s->soi_proto.pri_tcp.tcpsi_state;
        // Include active pre-established (SYN_SENT/SYN_RECEIVED for TUN PreMatch) and half-closed states;
        // exclude CLOSED, LISTEN, TIME_WAIT, and RESERVED.
        if(st<TSI_S_SYN_SENT || st>=TSI_S_TIME_WAIT)return NULL;
        ip=&s->soi_proto.pri_tcp.tcpsi_ini;
    }
    // insi_vflag is a bitmask on Darwin (dual-stack UDP can set INI_IPV4|INI_IPV6 or INI_IPV4|0x4).
    if(!(ip->insi_vflag & (q->ipv6?INI_IPV6:INI_IPV4)) || ntohs((uint16_t)ip->insi_lport)!=q->local_port)return NULL;
    const void *local=q->ipv6?(const void *)&ip->insi_laddr.ina_6:(const void *)&ip->insi_laddr.ina_46.i46a_addr4;
    const void *remote=q->ipv6?(const void *)&ip->insi_faddr.ina_6:(const void *)&ip->insi_faddr.ina_46.i46a_addr4;
    size_t size=q->ipv6?16:4;unsigned char zero[16]={0};
    // Only unconnected UDP can match an unspecified address / unknown remote.
    int unconnected=q->udp && ip->insi_fport==0 && !memcmp(remote,zero,size);
    if(memcmp(local,q->local,size) && !(unconnected && !memcmp(local,zero,size)))return NULL;
    if(q->destination && (ntohs((uint16_t)ip->insi_fport)!=q->remote_port || memcmp(remote,q->remote,size)) && !unconnected)return NULL;
    return ip;
}
static int token(task_name_t task,pid_t pid,uid_t uid,audit_token_t *value) {
    mach_msg_type_number_t n=TASK_AUDIT_TOKEN_COUNT;
    return task_info(task,TASK_AUDIT_TOKEN,(task_info_t)value,&n)==KERN_SUCCESS && n==TASK_AUDIT_TOKEN_COUNT && audit_token_to_pid(*value)==pid && audit_token_to_euid(*value)==uid;
}
static int transient_proc_err(int err) {
    return err==ESRCH || err==EPERM || err==EINVAL;
}
static int transient_fd_err(int err) {
    return err==EBADF || err==ENOENT || err==ESRCH || err==ENOTSOCK || err==ENOTSUP || err==EOPNOTSUPP || err==EINVAL || err==EPERM || err==EACCES;
}
static int scan_pid(
    pid_t pid,
    uid_t current,
    uint64_t deadline,
    const tideway_socket_query *query,
    struct proc_fdinfo **fds_ptr,
    int *fds_cap,
    unsigned *total,
    int *stage,
    pid_t *found,
    int *found_fd,
    uint64_t *found_socket,
    uint64_t *found_generation,
    task_name_t *task,
    audit_token_t *first
) {
    *stage=2;
    if(expired(deadline))return -1;
    struct proc_bsdinfo bsd={0};
    errno=0;
    int bsd_bytes=proc_pidinfo(pid,PROC_PIDTBSDINFO,1,&bsd,sizeof(bsd));
    if(bsd_bytes!=sizeof(bsd)) {
        if(bsd_bytes==0 || transient_proc_err(errno)){errno=0;return 0;}
        return -1;
    }
    if(bsd.pbi_pid!=(uint32_t)pid || bsd.pbi_uid!=current){errno=0;return 0;}
    // listpids includes zombies, which have no live descriptor table.
    if(bsd.pbi_status==SZOMB)return 0;
    *stage=3;errno=0;
    int cap=*fds_cap;
    int bytes=proc_pidinfo(pid,PROC_PIDLISTFDS,0,*fds_ptr,cap*(int)sizeof(**fds_ptr));
    if(bytes<=0) {
        if((bytes==0 && (!errno || transient_proc_err(errno))) || (bytes<0 && transient_proc_err(errno))){errno=0;return 0;}
        return -1;
    }
    while(bytes>=cap*(int)sizeof(**fds_ptr)) {
        if(cap>=MAX_PID_FDS+1 || expired(deadline))return -1;
        int needed=proc_pidinfo(pid,PROC_PIDLISTFDS,0,NULL,0);
        int next_cap=cap*2;
        if(needed>0) {
            int est=needed/(int)sizeof(**fds_ptr)+64;
            if(est>next_cap)next_cap=est;
        }
        if(next_cap>MAX_PID_FDS+1)next_cap=MAX_PID_FDS+1;
        if(next_cap<=cap)return -1;
        struct proc_fdinfo *grown=realloc(*fds_ptr,(size_t)next_cap*sizeof(**fds_ptr));
        if(!grown){errno=ENOMEM;return -1;}
        *fds_ptr=grown;*fds_cap=next_cap;cap=next_cap;errno=0;
        bytes=proc_pidinfo(pid,PROC_PIDLISTFDS,0,*fds_ptr,cap*(int)sizeof(**fds_ptr));
        if(bytes<=0) {
            if((bytes==0 && (!errno || transient_proc_err(errno))) || (bytes<0 && transient_proc_err(errno))){errno=0;return 0;}
            return -1;
        }
    }
    if(bytes%(int)sizeof(**fds_ptr))return -1;
    struct proc_fdinfo *fds=*fds_ptr;
    *total+=(unsigned)(bytes/sizeof(*fds));
    if(*total>MAX_TOTAL_FDS)return -1;
    for(int f=0;f<bytes/(int)sizeof(*fds);f++) {
        if(expired(deadline))return -1;
        if(fds[f].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
        *stage=4;struct socket_fdinfo info={0};errno=0;
        int fd_bytes=proc_pidfdinfo(pid,fds[f].proc_fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info));
        if(fd_bytes!=sizeof(info)) {
            if(fd_bytes==0 || transient_fd_err(errno)){errno=0;continue;}
            return -1;
        }
        const struct in_sockinfo *ip=match(&info.psi,query);if(!ip)continue;
        if(!info.psi.soi_so || !ip->insi_gencnt)return -1;
        // Duplicate descriptors of one socket in one process are equivalent;
        // multiple sockets or inherited/shared owners are ambiguous.
        if(*found) {if(*found!=pid || *found_socket!=info.psi.soi_so || *found_generation!=ip->insi_gencnt)return -1;continue;}
        *found=pid;*found_fd=fds[f].proc_fd;*found_socket=info.psi.soi_so;*found_generation=ip->insi_gencnt;
        *stage=5;if(task_name_for_pid(mach_task_self(),*found,task)!=KERN_SUCCESS || !token(*task,*found,current,first)){errno=EPERM;return -1;}
        // Bind the candidate to its execution identity immediately after discovery.
        struct socket_fdinfo check={0};
        if(proc_pidfdinfo(*found,*found_fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))return -1;
        const struct in_sockinfo *again=match(&check.psi,query);
        if(!again || check.psi.soi_so!=*found_socket || again->insi_gencnt!=*found_generation)return -1;
    }
    return 0;
}
static int find_owner(const tideway_socket_query *query, XP2Owner *owner) {
    char *path=owner->path;
    // Unprivileged UI-origin traffic only. Root / cross-user coverage needs a separate policy.
    if(!query || !owner || !query->local_port)return -EINVAL;
    uid_t current=query->principal_uid;
    if(!current || (geteuid()==0 ? !query->root_authorized : (getuid()!=geteuid() || current!=geteuid())))return -EPERM;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return 0;uint64_t deadline=start+SCAN_NS;if(query->budget_ns && query->budget_ns<SCAN_NS)deadline=start+query->budget_ns;
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids)),*after=calloc(MAX_PIDS+1,sizeof(*after));
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    task_name_t task=MACH_PORT_NULL;int result=-EIO;int stage=0;pid_t found=0;int found_fd=-1;uint64_t found_socket=0,found_generation=0;unsigned total=0;
    audit_token_t first={{0}},last={{0}};
    if(!pids || !after || !fds)goto done;
    stage=1;int count=inventory(pids,current);if(count<0 || expired(deadline))goto done;
    for(int p=0;p<count;p++) {
        if(scan_pid(pids[p],current,deadline,query,&fds,&fds_cap,&total,&stage,&found,&found_fd,&found_socket,&found_generation,&task,&first)!=0)goto done;
    }
    errno=0;
    if(!found || expired(deadline))goto done;
    stage=6;int n=inventory(after,current);if(n<0 || expired(deadline))goto done;
    // Scan only newly appeared PIDs in `after` for duplicate/inherited socket owners;
    // unrelated PIDs exiting between snapshots do not invalidate `found`.
    int found_in_after=0;
    int i=0,j=0;
    while(j<n) {
        if(after[j]==found)found_in_after=1;
        if(i<count && pids[i]<after[j]) {
            i++;
        } else if(i<count && pids[i]==after[j]) {
            i++;j++;
        } else {
            pid_t npid=after[j++];
            if(scan_pid(npid,current,deadline,query,&fds,&fds_cap,&total,&stage,&found,&found_fd,&found_socket,&found_generation,&task,&first)!=0)goto done;
        }
    }
    if(!found_in_after || expired(deadline))goto done;
    struct socket_fdinfo check={0};
    if(proc_pidfdinfo(found,found_fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))goto done;
    const struct in_sockinfo *again=match(&check.psi,query);
    if(!again || check.psi.soi_so!=found_socket || again->insi_gencnt!=found_generation)goto done;
    stage=7;int length=proc_pidpath_audittoken(&first,path,4096);
    if(length<=0 || length>=4096 || path[0]!='/' || !token(task,found,current,&last) || memcmp(&first,&last,sizeof(first)) || expired(deadline))goto done;
    struct proc_bsdinfo bsd={0};
    if(proc_pidinfo(found,PROC_PIDTBSDINFO,0,&bsd,sizeof(bsd))!=sizeof(bsd) || bsd.pbi_uid!=current || !audit_token_to_pidversion(last))goto done;
    owner->pid=found;owner->uid=current;owner->gid=bsd.pbi_gid;owner->execution_version=audit_token_to_pidversion(last);
    owner->start_seconds=bsd.pbi_start_tvsec;owner->start_microseconds=bsd.pbi_start_tvusec;
    owner->fd=found_fd;owner->socket_generation=found_generation;owner->socket_object=found_socket;
    result=1;
 done:
    if(task!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),task);
    if(result!=1){owner->fd=stage;result=expired(deadline)?-ETIMEDOUT:(errno?-errno:-EIO);}
    free(fds);free(pids);free(after);return result;
}

static int parse_socket_query(int protocol,const char *source,int sport,const char *destination,int dport,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,tideway_socket_query *query) {
    if(!query || !source || !destination || sport<=0 || sport>65535 || dport<=0 || dport>65535 || (protocol!=6 && protocol!=17))return EINVAL;
    memset(query,0,sizeof(*query));query->udp=protocol==17;query->destination=1;
    query->principal_uid=principal_uid;query->root_authorized=root_authorized;query->local_port=(uint16_t)sport;query->remote_port=(uint16_t)dport;query->budget_ns=budget_ns;
    static const unsigned char v4map[12]={0,0,0,0,0,0,0,0,0,0,0xff,0xff};
    struct in6_addr s6,d6;
    if(inet_pton(AF_INET,source,query->local)==1) {
        if(inet_pton(AF_INET,destination,query->remote)==1) {
        } else if(inet_pton(AF_INET6,destination,&d6)==1 && !memcmp(&d6,v4map,12)) {
            memcpy(query->remote,d6.s6_addr+12,4);
        } else {
            return EINVAL;
        }
    } else if(inet_pton(AF_INET6,source,&s6)==1) {
        if(!memcmp(&s6,v4map,12)) {
            memcpy(query->local,s6.s6_addr+12,4);
            if(inet_pton(AF_INET,destination,query->remote)==1) {
            } else if(inet_pton(AF_INET6,destination,&d6)==1 && !memcmp(&d6,v4map,12)) {
                memcpy(query->remote,d6.s6_addr+12,4);
            } else {
                return EINVAL;
            }
        } else {
            query->ipv6=1;
            memcpy(query->local,&s6,16);
            if(inet_pton(AF_INET6,destination,&d6)!=1 || !memcmp(&d6,v4map,12))return EINVAL;
            memcpy(query->remote,&d6,16);
        }
    } else {
        return EINVAL;
    }
    return 0;
}

static int scan_pid_entries(
    pid_t pid,
    uid_t current,
    uint64_t deadline,
    struct proc_fdinfo **fds_ptr,
    int *fds_cap,
    unsigned *total,
    int *stage,
    XP3SocketEntry **entries_ptr,
    int *entry_count,
    int *entry_cap
) {
    *stage=2;
    if(expired(deadline))return -1;
    struct proc_bsdinfo bsd={0};
    errno=0;
    int bsd_bytes=proc_pidinfo(pid,PROC_PIDTBSDINFO,1,&bsd,sizeof(bsd));
    if(bsd_bytes!=sizeof(bsd)) {
        if(bsd_bytes==0 || transient_proc_err(errno)){errno=0;return 0;}
        return -1;
    }
    if(bsd.pbi_pid!=(uint32_t)pid || bsd.pbi_uid!=current){errno=0;return 0;}
    if(bsd.pbi_status==SZOMB)return 0;
    *stage=3;errno=0;
    int cap=*fds_cap;
    int bytes=proc_pidinfo(pid,PROC_PIDLISTFDS,0,*fds_ptr,cap*(int)sizeof(**fds_ptr));
    if(bytes<=0) {
        if((bytes==0 && (!errno || transient_proc_err(errno))) || (bytes<0 && transient_proc_err(errno))){errno=0;return 0;}
        return -1;
    }
    while(bytes>=cap*(int)sizeof(**fds_ptr)) {
        if(cap>=MAX_PID_FDS+1 || expired(deadline))return -1;
        int needed=proc_pidinfo(pid,PROC_PIDLISTFDS,0,NULL,0);
        int next_cap=cap*2;
        if(needed>0) {
            int est=needed/(int)sizeof(**fds_ptr)+64;
            if(est>next_cap)next_cap=est;
        }
        if(next_cap>MAX_PID_FDS+1)next_cap=MAX_PID_FDS+1;
        if(next_cap<=cap)return -1;
        struct proc_fdinfo *grown=realloc(*fds_ptr,(size_t)next_cap*sizeof(**fds_ptr));
        if(!grown){errno=ENOMEM;return -1;}
        *fds_ptr=grown;*fds_cap=next_cap;cap=next_cap;errno=0;
        bytes=proc_pidinfo(pid,PROC_PIDLISTFDS,0,*fds_ptr,cap*(int)sizeof(**fds_ptr));
        if(bytes<=0) {
            if((bytes==0 && (!errno || transient_proc_err(errno))) || (bytes<0 && transient_proc_err(errno))){errno=0;return 0;}
            return -1;
        }
    }
    if(bytes%(int)sizeof(**fds_ptr))return -1;
    struct proc_fdinfo *fds=*fds_ptr;
    *total+=(unsigned)(bytes/sizeof(*fds));
    if(*total>524288)return -1;
    for(int f=0;f<bytes/(int)sizeof(*fds);f++) {
        if(expired(deadline))return -1;
        if(fds[f].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
        *stage=4;struct socket_fdinfo info={0};errno=0;
        int fd_bytes=proc_pidfdinfo(pid,fds[f].proc_fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info));
        if(fd_bytes!=sizeof(info)) {
            if(fd_bytes==0 || transient_fd_err(errno)){errno=0;continue;}
            return -1;
        }
        const struct socket_info *s=&info.psi;
        if(s->soi_family!=AF_INET && s->soi_family!=AF_INET6)continue;
        const struct in_sockinfo *ip=NULL;
        uint8_t udp=0;
        if(s->soi_kind==SOCKINFO_IN && s->soi_type==SOCK_DGRAM && s->soi_protocol==IPPROTO_UDP) {
            udp=1;
            ip=&s->soi_proto.pri_in;
        } else if(s->soi_kind==SOCKINFO_TCP && s->soi_type==SOCK_STREAM && s->soi_protocol==IPPROTO_TCP) {
            int st=s->soi_proto.pri_tcp.tcpsi_state;
            if(st<TSI_S_SYN_SENT || st>=TSI_S_TIME_WAIT)continue;
            ip=&s->soi_proto.pri_tcp.tcpsi_ini;
        } else {
            continue;
        }
        if(!s->soi_so || !ip->insi_gencnt || !ip->insi_lport)continue;
        if(*entry_count>=*entry_cap) {
            if(*entry_cap>=65536){errno=EOVERFLOW;return -1;}
            int next_cap=(*entry_cap)*2;
            if(next_cap>65536)next_cap=65536;
            XP3SocketEntry *grown=realloc(*entries_ptr,(size_t)next_cap*sizeof(**entries_ptr));
            if(!grown){errno=ENOMEM;return -1;}
            *entries_ptr=grown;*entry_cap=next_cap;
        }
        XP3SocketEntry *e=&(*entries_ptr)[(*entry_count)++];
        memset(e,0,sizeof(*e));
        e->pid=pid;
        e->fd=fds[f].proc_fd;
        e->family=s->soi_family;
        e->udp=udp;
        e->vflag=ip->insi_vflag;
        e->local_port=ntohs((uint16_t)ip->insi_lport);
        e->remote_port=ntohs((uint16_t)ip->insi_fport);
        memcpy(e->local4,&ip->insi_laddr.ina_46.i46a_addr4,4);
        memcpy(e->remote4,&ip->insi_faddr.ina_46.i46a_addr4,4);
        memcpy(e->local6,&ip->insi_laddr.ina_6,16);
        memcpy(e->remote6,&ip->insi_faddr.ina_6,16);
        e->socket_object=s->soi_so;
        e->socket_generation=ip->insi_gencnt;
    }
    return 0;
}

int xp3_socket_inventory(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,XP3SocketEntry **out_entries,int *out_count,pid_t **out_pids,int *out_pid_count,int *out_stage) {
    if(out_entries)*out_entries=NULL;
    if(out_count)*out_count=0;
    if(out_pids)*out_pids=NULL;
    if(out_pid_count)*out_pid_count=0;
    if(out_stage)*out_stage=0;
    if(!out_entries || !out_count || !out_pids || !out_pid_count)return EINVAL;
    uid_t current=principal_uid;
    if(!current || (geteuid()==0 ? !root_authorized : (getuid()!=geteuid() || current!=geteuid())))return EPERM;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return EIO;
    uint64_t deadline=start+(budget_ns?budget_ns:SCAN_NS);
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids));
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    int entry_cap=256,entry_count=0;
    XP3SocketEntry *entries=calloc((size_t)entry_cap,sizeof(*entries));
    int stage=0;unsigned total=0;int rc=EIO;
    if(!pids || !fds || !entries){rc=ENOMEM;goto fail;}
    stage=1;int count=inventory(pids,current);if(count<0 || expired(deadline)){rc=expired(deadline)?ETIMEDOUT:(errno?:EIO);goto fail;}
    for(int p=0;p<count;p++) {
        if(scan_pid_entries(pids[p],current,deadline,&fds,&fds_cap,&total,&stage,&entries,&entry_count,&entry_cap)!=0){
            rc=expired(deadline)?ETIMEDOUT:(errno?:EIO);goto fail;
        }
    }
    free(fds);
    *out_entries=entries;*out_count=entry_count;*out_pids=pids;*out_pid_count=count;
    if(out_stage)*out_stage=stage;
    return 0;
 fail:
    if(out_stage)*out_stage=stage;
    free(entries);free(fds);free(pids);
    return rc;
}

int xp3_scan_extra_pids(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,const pid_t *known_pids,int known_count,XP3SocketEntry **out_entries,int *out_count,pid_t **out_all_pids,int *out_all_pid_count,int *out_had_new_pids,int *out_stage) {
    if(out_entries)*out_entries=NULL;
    if(out_count)*out_count=0;
    if(out_all_pids)*out_all_pids=NULL;
    if(out_all_pid_count)*out_all_pid_count=0;
    if(out_had_new_pids)*out_had_new_pids=0;
    if(out_stage)*out_stage=0;
    if(!out_entries || !out_count || !out_all_pids || !out_all_pid_count || !out_had_new_pids)return EINVAL;
    uid_t current=principal_uid;
    if(!current || (geteuid()==0 ? !root_authorized : (getuid()!=geteuid() || current!=geteuid())))return EPERM;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return EIO;
    uint64_t deadline=start+(budget_ns?budget_ns:SCAN_NS);
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids));
    if(!pids)return ENOMEM;
    int stage=1;int n=inventory(pids,current);if(n<0 || expired(deadline)){int rc=expired(deadline)?ETIMEDOUT:(errno?:EIO);free(pids);if(out_stage)*out_stage=stage;return rc;}
    int i=0,j=0,has_new=0;
    while(j<n) {
        if(i<known_count && known_pids[i]<pids[j])i++;
        else if(i<known_count && known_pids[i]==pids[j]){i++;j++;}
        else{has_new=1;break;}
    }
    if(!has_new) {
        free(pids);
        if(out_stage)*out_stage=stage;
        return 0;
    }
    *out_had_new_pids=1;
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    int entry_cap=64,entry_count=0;
    XP3SocketEntry *entries=calloc((size_t)entry_cap,sizeof(*entries));
    unsigned total=0;int rc=EIO;
    if(!fds || !entries){rc=ENOMEM;goto fail;}
    i=0;j=0;
    while(j<n) {
        if(i<known_count && known_pids[i]<pids[j]){i++;}
        else if(i<known_count && known_pids[i]==pids[j]){i++;j++;}
        else {
            pid_t npid=pids[j++];
            if(scan_pid_entries(npid,current,deadline,&fds,&fds_cap,&total,&stage,&entries,&entry_count,&entry_cap)!=0){
                rc=expired(deadline)?ETIMEDOUT:(errno?:EIO);goto fail;
            }
        }
    }
    free(fds);
    *out_entries=entries;*out_count=entry_count;*out_all_pids=pids;*out_all_pid_count=n;
    if(out_stage)*out_stage=stage;
    return 0;
 fail:
    if(out_stage)*out_stage=stage;
    free(entries);free(fds);free(pids);
    return rc;
}

void xp3_free_inventory(XP3SocketEntry *entries,pid_t *pids) {
    free(entries);
    free(pids);
}

static int finalize_verified_owner(
    task_name_t task,
    int32_t pid,
    int32_t fd,
    uint64_t socket_object,
    uint64_t socket_generation,
    uid_t current,
    uint64_t deadline,
    const audit_token_t *first,
    uint64_t cached_start_sec,
    uint64_t cached_start_usec,
    uint32_t cached_pidversion,
    int *out_path_cache_hit,
    XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != sizeof(bsd) || bsd.pbi_uid != current) {
        return EPERM;
    }
    uint32_t pidversion = (uint32_t)audit_token_to_pidversion(*first);
    if (!pidversion) {
        return EPERM;
    }
    int can_skip_path = cached_pidversion != 0
        && cached_pidversion == pidversion
        && cached_start_sec == (uint64_t)bsd.pbi_start_tvsec
        && cached_start_usec == (uint64_t)bsd.pbi_start_tvusec;

    audit_token_t last = {{0}};
    if (can_skip_path) {
        if (!token(task, pid, current, &last) || memcmp(first, &last, sizeof(*first)) != 0 || expired(deadline)) {
            return expired(deadline) ? ETIMEDOUT : EPERM;
        }
        owner->path[0] = '\0';
        if (out_path_cache_hit) *out_path_cache_hit = 1;
    } else {
        int length = proc_pidpath_audittoken((audit_token_t *)first, owner->path, 4096);
        if (length <= 0 || length >= 4096 || owner->path[0] != '/' ||
            !token(task, pid, current, &last) || memcmp(first, &last, sizeof(*first)) != 0 || expired(deadline)) {
            return expired(deadline) ? ETIMEDOUT : EPERM;
        }
    }

    owner->pid = (uint32_t)pid;
    owner->uid = current;
    owner->gid = bsd.pbi_gid;
    owner->execution_version = (uint32_t)audit_token_to_pidversion(last);
    owner->start_seconds = bsd.pbi_start_tvsec;
    owner->start_microseconds = bsd.pbi_start_tvusec;
    owner->fd = fd;
    owner->socket_generation = socket_generation;
    owner->socket_object = socket_object;
    return 0;
}

int xp3_verify_socket_owner_cached(
    int protocol, const char *source, int sport,
    const char *destination, int dport,
    int32_t pid, int32_t fd, uint64_t socket_object, uint64_t socket_generation,
    uint64_t budget_ns, uint32_t principal_uid, int root_authorized,
    uint64_t cached_start_sec, uint64_t cached_start_usec, uint32_t cached_pidversion,
    int *out_path_cache_hit, XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    if (!owner || pid <= 0 || fd < 0 || !socket_object || !socket_generation) return EINVAL;
    memset(owner, 0, sizeof(*owner));
    tideway_socket_query query = {0};
    int perr = parse_socket_query(protocol, source, sport, destination, dport, budget_ns, principal_uid, root_authorized, &query);
    if (perr != 0) return perr;
    uid_t current = query.principal_uid;
    if (!current || (geteuid() == 0 ? !query.root_authorized : (getuid() != geteuid() || current != geteuid()))) return EPERM;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!start) return EIO;
    uint64_t deadline = start + (query.budget_ns ? query.budget_ns : SCAN_NS);
    task_name_t task = MACH_PORT_NULL;
    int stage = 4;
    int result = ENOENT;
    audit_token_t first = {{0}};
    struct socket_fdinfo check = {0};
    errno = 0;
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
        result = errno ? errno : ENOENT;
        goto done;
    }
    const struct in_sockinfo *matched = match(&check.psi, &query);
    if (!matched || check.psi.soi_so != socket_object || matched->insi_gencnt != socket_generation) {
        result = ENOENT;
        goto done;
    }
    stage = 5;
    if (task_name_for_pid(mach_task_self(), pid, &task) != KERN_SUCCESS || !token(task, pid, current, &first)) {
        result = EPERM;
        goto done;
    }
    stage = 6;
    errno = 0;
    memset(&check, 0, sizeof(check));
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
        result = errno ? errno : ESTALE;
        goto done;
    }
    const struct in_sockinfo *again = match(&check.psi, &query);
    if (!again || check.psi.soi_so != socket_object || again->insi_gencnt != socket_generation) {
        result = ESTALE;
        goto done;
    }
    stage = 7;
    result = finalize_verified_owner(
        task, pid, fd, socket_object, socket_generation, current, deadline, &first,
        cached_start_sec, cached_start_usec, cached_pidversion, out_path_cache_hit, owner
    );
 done:
    if (task != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), task);
    if (result != 0) { owner->fd = stage; }
    return result;
}

int xp3_verify_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner) {
    return xp3_verify_socket_owner_cached(protocol, source, sport, destination, dport, pid, fd, socket_object, socket_generation, budget_ns, principal_uid, root_authorized, 0, 0, 0, NULL, owner);
}

int xp3_verify_pid_socket_owner(
    int protocol, const char *source, int sport,
    const char *destination, int dport,
    int32_t candidate_pid, uint64_t budget_ns,
    uint32_t principal_uid, int root_authorized,
    uint64_t cached_start_sec, uint64_t cached_start_usec, uint32_t cached_pidversion,
    int *out_path_cache_hit, XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    if (!owner || candidate_pid <= 0) return EINVAL;
    memset(owner, 0, sizeof(*owner));
    tideway_socket_query query = {0};
    int perr = parse_socket_query(protocol, source, sport, destination, dport, budget_ns, principal_uid, root_authorized, &query);
    if (perr != 0) return perr;
    uid_t current = query.principal_uid;
    if (!current || (geteuid() == 0 ? !query.root_authorized : (getuid() != geteuid() || current != geteuid()))) return EPERM;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!start) return EIO;
    uint64_t deadline = start + (query.budget_ns ? query.budget_ns : SCAN_NS);

    int stage = 2;
    struct proc_bsdinfo bsd = {0};
    errno = 0;
    int bsd_bytes = proc_pidinfo(candidate_pid, PROC_PIDTBSDINFO, 1, &bsd, sizeof(bsd));
    if (bsd_bytes != sizeof(bsd)) {
        owner->fd = stage;
        return (bsd_bytes == 0 || transient_proc_err(errno)) ? ENOENT : (errno ? errno : EIO);
    }
    if (bsd.pbi_pid != (uint32_t)candidate_pid || bsd.pbi_uid != current || bsd.pbi_status == SZOMB) {
        owner->fd = stage;
        return ENOENT;
    }

    stage = 3;
    int fds_cap = 256;
    struct proc_fdinfo *fds = malloc((size_t)fds_cap * sizeof(*fds));
    if (!fds) {
        owner->fd = stage;
        return ENOMEM;
    }
    task_name_t task = MACH_PORT_NULL;
    int result = ENOENT;

    errno = 0;
    int bytes = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, fds, fds_cap * (int)sizeof(*fds));
    if (bytes <= 0) {
        result = ((bytes == 0 && (!errno || transient_proc_err(errno))) || (bytes < 0 && transient_proc_err(errno))) ? ENOENT : (errno ? errno : EIO);
        goto done;
    }
    while (bytes >= fds_cap * (int)sizeof(*fds)) {
        if (fds_cap >= MAX_PID_FDS + 1 || expired(deadline)) {
            result = expired(deadline) ? ETIMEDOUT : EOVERFLOW;
            goto done;
        }
        int needed = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, NULL, 0);
        int next_cap = fds_cap * 2;
        if (needed > 0) {
            int est = needed / (int)sizeof(*fds) + 64;
            if (est > next_cap) next_cap = est;
        }
        if (next_cap > MAX_PID_FDS + 1) next_cap = MAX_PID_FDS + 1;
        if (next_cap <= fds_cap) {
            result = EOVERFLOW;
            goto done;
        }
        struct proc_fdinfo *grown = realloc(fds, (size_t)next_cap * sizeof(*fds));
        if (!grown) {
            result = ENOMEM;
            goto done;
        }
        fds = grown;
        fds_cap = next_cap;
        errno = 0;
        bytes = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, fds, fds_cap * (int)sizeof(*fds));
        if (bytes <= 0) {
            result = ((bytes == 0 && (!errno || transient_proc_err(errno))) || (bytes < 0 && transient_proc_err(errno))) ? ENOENT : (errno ? errno : EIO);
            goto done;
        }
    }
    if (bytes % (int)sizeof(*fds)) {
        result = EIO;
        goto done;
    }

    int count = bytes / (int)sizeof(*fds);
    for (int f = 0; f < count; f++) {
        if (expired(deadline)) {
            result = ETIMEDOUT;
            goto done;
        }
        if (fds[f].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        stage = 4;
        struct socket_fdinfo info = {0};
        errno = 0;
        int fd_bytes = proc_pidfdinfo(candidate_pid, fds[f].proc_fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info));
        if (fd_bytes != sizeof(info)) {
            if (fd_bytes == 0 || transient_fd_err(errno)) { errno = 0; continue; }
            result = errno ? errno : EIO;
            goto done;
        }
        const struct in_sockinfo *matched = match(&info.psi, &query);
        if (!matched || !info.psi.soi_so || !matched->insi_gencnt) continue;

        int32_t matched_fd = fds[f].proc_fd;
        uint64_t matched_so = info.psi.soi_so;
        uint64_t matched_gen = matched->insi_gencnt;

        stage = 5;
        audit_token_t first = {{0}};
        if (task_name_for_pid(mach_task_self(), candidate_pid, &task) != KERN_SUCCESS || !token(task, candidate_pid, current, &first)) {
            result = EPERM;
            goto done;
        }
        stage = 6;
        struct socket_fdinfo check = {0};
        errno = 0;
        if (proc_pidfdinfo(candidate_pid, matched_fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
            result = errno ? errno : ESTALE;
            goto done;
        }
        const struct in_sockinfo *again = match(&check.psi, &query);
        if (!again || check.psi.soi_so != matched_so || again->insi_gencnt != matched_gen) {
            result = ESTALE;
            goto done;
        }
        stage = 7;
        result = finalize_verified_owner(
            task, candidate_pid, matched_fd, matched_so, matched_gen, current, deadline, &first,
            cached_start_sec, cached_start_usec, cached_pidversion, out_path_cache_hit, owner
        );
        goto done;
    }

 done:
    if (task != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), task);
    free(fds);
    if (result != 0) { owner->fd = stage; }
    return result;
}

// Private direct-Go adapter. This does not authenticate a process or expand root permissions.
int xp3_connection_owner(int protocol,const char *source,int sport,const char *destination,int dport,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner) {
    if(!owner)return EINVAL;
    memset(owner,0,sizeof(*owner)); tideway_socket_query query={0};
    int perr=parse_socket_query(protocol,source,sport,destination,dport,budget_ns,principal_uid,root_authorized,&query);
    if(perr!=0)return perr;
    int result=find_owner(&query,owner);return result==1?0:(result<0?-result:ENOENT);
}
