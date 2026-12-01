//go:build darwin && cgo

#include "socket_owner.h"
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
static const struct in_sockinfo *match(const struct socket_info *s,const xiliu_socket_query *q) {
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
    return err == ESRCH || err == EPERM || err == EINVAL;
}
static int transient_fd_err(int err) {
    return err == EBADF || err == ENOENT || err == ESRCH || err == ENOTSOCK || err == ENOTSUP || err == EOPNOTSUPP || err == EINVAL || err == EPERM || err == EACCES;
}
static int scan_pid(
    pid_t pid,
    uid_t current,
    uint64_t deadline,
    const xiliu_socket_query *query,
    struct proc_fdinfo **fds_ptr,
    int *fds_cap,
    unsigned *total,
    pid_t *found,
    int *found_fd,
    uint64_t *found_socket,
    uint64_t *found_generation,
    task_name_t *task,
    audit_token_t *first
) {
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
    errno=0;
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
        struct socket_fdinfo info={0};
        errno=0;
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
        if(task_name_for_pid(mach_task_self(),*found,task)!=KERN_SUCCESS || !token(*task,*found,current,first))return -1;
        // Bind the candidate to its execution identity immediately after discovery.
        struct socket_fdinfo check={0};
        if(proc_pidfdinfo(*found,*found_fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))return -1;
        const struct in_sockinfo *again=match(&check.psi,query);
        if(!again || check.psi.soi_so!=*found_socket || again->insi_gencnt!=*found_generation)return -1;
    }
    return 0;
}
int xiliu_socket_owner(const xiliu_socket_query *query,char path[4096],uint32_t *uid) {
    // Unprivileged UI-origin traffic only. Root / cross-user coverage needs a separate policy.
    uid_t current=geteuid();if(!current || getuid()!=current || !query || !path || !uid || !query->local_port)return 0;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return 0;uint64_t deadline=start+SCAN_NS;if(query->budget_ns && query->budget_ns<SCAN_NS)deadline=start+query->budget_ns;
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids)),*after=calloc(MAX_PIDS+1,sizeof(*after));
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    task_name_t task=MACH_PORT_NULL;int result=0;pid_t found=0;int found_fd=-1;uint64_t found_socket=0,found_generation=0;unsigned total=0;
    audit_token_t first={{0}},last={{0}};
    if(!pids || !after || !fds)goto done;
    int count=inventory(pids,current);if(count<0 || expired(deadline))goto done;
    for(int p=0;p<count;p++) {
        if(scan_pid(pids[p],current,deadline,query,&fds,&fds_cap,&total,&found,&found_fd,&found_socket,&found_generation,&task,&first)!=0)goto done;
    }
    errno=0;
    if(!found || expired(deadline))goto done;
    int n=inventory(after,current);if(n<0 || expired(deadline))goto done;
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
            if(scan_pid(npid,current,deadline,query,&fds,&fds_cap,&total,&found,&found_fd,&found_socket,&found_generation,&task,&first)!=0)goto done;
        }
    }
    if(!found_in_after || expired(deadline))goto done;
    struct socket_fdinfo check={0};
    if(proc_pidfdinfo(found,found_fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))goto done;
    const struct in_sockinfo *again=match(&check.psi,query);
    if(!again || check.psi.soi_so!=found_socket || again->insi_gencnt!=found_generation)goto done;
    int length=proc_pidpath_audittoken(&first,path,4096);
    if(length<=0 || length>=4096 || path[0]!='/' || !token(task,found,current,&last) || memcmp(&first,&last,sizeof(first)) || expired(deadline))goto done;
    *uid=current;result=1;
 done:
    if(task!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),task);
    free(fds);free(pids);free(after);return result;
}

static int scan_pid_entries(
    pid_t pid,
    uid_t current,
    uint64_t deadline,
    struct proc_fdinfo **fds_ptr,
    int *fds_cap,
    unsigned *total,
    xiliu_socket_entry **entries_ptr,
    int *entry_count,
    int *entry_cap
) {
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
    errno=0;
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
        struct socket_fdinfo info={0};errno=0;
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
            if(*entry_cap>=65536)return -1;
            int next_cap=(*entry_cap)*2;
            if(next_cap>65536)next_cap=65536;
            xiliu_socket_entry *grown=realloc(*entries_ptr,(size_t)next_cap*sizeof(**entries_ptr));
            if(!grown)return -1;
            *entries_ptr=grown;*entry_cap=next_cap;
        }
        xiliu_socket_entry *e=&(*entries_ptr)[(*entry_count)++];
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

int xiliu_socket_inventory(uint64_t budget_ns,xiliu_socket_entry **out_entries,int *out_count,pid_t **out_pids,int *out_pid_count) {
    if(out_entries)*out_entries=NULL;
    if(out_count)*out_count=0;
    if(out_pids)*out_pids=NULL;
    if(out_pid_count)*out_pid_count=0;
    uid_t current=geteuid();
    if(!current || getuid()!=current || !out_entries || !out_count || !out_pids || !out_pid_count)return 0;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return 0;
    uint64_t deadline=start+(budget_ns?budget_ns:SCAN_NS);
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids));
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    int entry_cap=256,entry_count=0;
    xiliu_socket_entry *entries=calloc((size_t)entry_cap,sizeof(*entries));
    unsigned total=0;
    if(!pids || !fds || !entries)goto fail;
    int count=inventory(pids,current);if(count<0 || expired(deadline))goto fail;
    for(int p=0;p<count;p++) {
        if(scan_pid_entries(pids[p],current,deadline,&fds,&fds_cap,&total,&entries,&entry_count,&entry_cap)!=0)goto fail;
    }
    free(fds);
    *out_entries=entries;*out_count=entry_count;*out_pids=pids;*out_pid_count=count;
    return 1;
 fail:
    free(entries);free(fds);free(pids);
    return 0;
}

int xiliu_scan_extra_pids(uint64_t budget_ns,const pid_t *known_pids,int known_count,xiliu_socket_entry **out_entries,int *out_count,pid_t **out_all_pids,int *out_all_pid_count,int *out_had_new_pids) {
    if(out_entries)*out_entries=NULL;
    if(out_count)*out_count=0;
    if(out_all_pids)*out_all_pids=NULL;
    if(out_all_pid_count)*out_all_pid_count=0;
    if(out_had_new_pids)*out_had_new_pids=0;
    uid_t current=geteuid();
    if(!current || getuid()!=current || !out_entries || !out_count || !out_all_pids || !out_all_pid_count || !out_had_new_pids)return 0;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return 0;
    uint64_t deadline=start+(budget_ns?budget_ns:SCAN_NS);
    pid_t *pids=calloc(MAX_PIDS+1,sizeof(*pids));
    if(!pids)return 0;
    int n=inventory(pids,current);if(n<0 || expired(deadline)){free(pids);return 0;}
    int i=0,j=0,has_new=0;
    while(j<n) {
        if(i<known_count && known_pids[i]<pids[j])i++;
        else if(i<known_count && known_pids[i]==pids[j]){i++;j++;}
        else{has_new=1;break;}
    }
    if(!has_new) {
        free(pids);
        return 1;
    }
    *out_had_new_pids=1;
    int fds_cap=MAX_FDS+1;
    struct proc_fdinfo *fds=calloc((size_t)fds_cap,sizeof(*fds));
    int entry_cap=64,entry_count=0;
    xiliu_socket_entry *entries=calloc((size_t)entry_cap,sizeof(*entries));
    unsigned total=0;
    if(!fds || !entries)goto fail;
    i=0;j=0;
    while(j<n) {
        if(i<known_count && known_pids[i]<pids[j]){i++;}
        else if(i<known_count && known_pids[i]==pids[j]){i++;j++;}
        else {
            pid_t npid=pids[j++];
            if(scan_pid_entries(npid,current,deadline,&fds,&fds_cap,&total,&entries,&entry_count,&entry_cap)!=0)goto fail;
        }
    }
    free(fds);
    *out_entries=entries;*out_count=entry_count;*out_all_pids=pids;*out_all_pid_count=n;
    return 1;
 fail:
    free(entries);free(fds);free(pids);
    return 0;
}

void xiliu_free_inventory(xiliu_socket_entry *entries,pid_t *pids) {
    free(entries);
    free(pids);
}

int xiliu_verify_socket_owner(const xiliu_socket_query *query,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,char path[4096],uint32_t *uid) {
    uid_t current=geteuid();
    if(!current || getuid()!=current || !query || !path || !uid || !query->local_port || pid<=0 || fd<0 || !socket_object || !socket_generation)return 0;
    uint64_t start=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);if(!start)return 0;
    uint64_t deadline=start+(query->budget_ns?query->budget_ns:SCAN_NS);
    task_name_t task=MACH_PORT_NULL;int result=0;
    audit_token_t first={{0}},last={{0}};
    struct socket_fdinfo check={0};
    if(proc_pidfdinfo(pid,fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))goto done;
    const struct in_sockinfo *matched=match(&check.psi,query);
    if(!matched || check.psi.soi_so!=socket_object || matched->insi_gencnt!=socket_generation)goto done;
    if(task_name_for_pid(mach_task_self(),pid,&task)!=KERN_SUCCESS || !token(task,pid,current,&first))goto done;
    memset(&check,0,sizeof(check));
    if(proc_pidfdinfo(pid,fd,PROC_PIDFDSOCKETINFO,&check,sizeof(check))!=sizeof(check))goto done;
    const struct in_sockinfo *again=match(&check.psi,query);
    if(!again || check.psi.soi_so!=socket_object || again->insi_gencnt!=socket_generation)goto done;
    int length=proc_pidpath_audittoken(&first,path,4096);
    if(length<=0 || length>=4096 || path[0]!='/' || !token(task,pid,current,&last) || memcmp(&first,&last,sizeof(first)) || expired(deadline))goto done;
    *uid=current;result=1;
 done:
    if(task!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),task);
    return result;
}
