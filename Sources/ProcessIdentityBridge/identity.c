#include "ProcessIdentityBridge.h"
#include <mach/mach.h>
#include <libproc.h>
#include <bsm/libbsm.h>
#include <sys/proc_info.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <arpa/inet.h>
#include <time.h>

_Static_assert(sizeof(audit_token_t)==32,"audit token ABI");
_Static_assert(PROC_PIDPATHINFO_MAXSIZE<=4096,"process path ABI");
struct XPProcessHandle {task_name_t task;XPProcessSnapshot snapshot;};

static int snapshot(task_name_t task,int32_t pid,XPProcessSnapshot *value,int *pe,int *me) {
    audit_token_t before={{0}},after={{0}};
    mach_msg_type_number_t count=TASK_AUDIT_TOKEN_COUNT;
    kern_return_t result=task_info(task,TASK_AUDIT_TOKEN,(task_info_t)&before,&count);
    if(result!=KERN_SUCCESS || count!=TASK_AUDIT_TOKEN_COUNT){*me=result==KERN_SUCCESS?KERN_FAILURE:result;return -1;}
    if(audit_token_to_pid(before)!=pid){*pe=ESRCH;return -1;}
    struct proc_bsdinfo bsd={0};
    errno=0;
    if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&bsd,sizeof(bsd))!=sizeof(bsd)){*pe=errno?errno:ESRCH;return -1;}
    if(bsd.pbi_pid!=(uint32_t)pid || bsd.pbi_status==5 || bsd.pbi_start_tvsec==0 || bsd.pbi_start_tvusec>=1000000 ||
       bsd.pbi_uid!=audit_token_to_euid(before) || bsd.pbi_ruid!=audit_token_to_ruid(before) ||
       bsd.pbi_gid!=audit_token_to_egid(before) || bsd.pbi_rgid!=audit_token_to_rgid(before)){*pe=ESRCH;return -1;}
    memset(value,0,sizeof(*value));errno=0;
    int length=proc_pidpath_audittoken(&before,value->executable_path,sizeof(value->executable_path));
    if(length<=0 || length>=sizeof(value->executable_path) || value->executable_path[0]!='/'){*pe=errno?errno:ESRCH;return -1;}
    count=TASK_AUDIT_TOKEN_COUNT;
    result=task_info(task,TASK_AUDIT_TOKEN,(task_info_t)&after,&count);
    if(result!=KERN_SUCCESS || count!=TASK_AUDIT_TOKEN_COUNT){*me=result==KERN_SUCCESS?KERN_FAILURE:result;return -1;}
    if(memcmp(&before,&after,sizeof(before))){*pe=ESTALE;return -1;}
    value->pid=pid;value->uid=audit_token_to_ruid(before);value->euid=audit_token_to_euid(before);
    value->gid=audit_token_to_rgid(before);value->egid=audit_token_to_egid(before);
    value->execution_version=(uint32_t)audit_token_to_pidversion(before);
    value->start_seconds=bsd.pbi_start_tvsec;value->start_microseconds=bsd.pbi_start_tvusec;
    memcpy(value->audit_token,&before,sizeof(before));return 0;
}
XPProcessHandle *xp_process_open(int32_t pid,XPProcessSnapshot *value,int *pe,int *me) {
    *pe=0;*me=0;
    if(pid<=0){*pe=EINVAL;return NULL;}
    XPProcessHandle *handle=calloc(1,sizeof(*handle));if(!handle){*pe=ENOMEM;return NULL;}
    kern_return_t result=task_name_for_pid(mach_task_self(),pid,&handle->task);
    if(result!=KERN_SUCCESS){*me=result;free(handle);return NULL;}
    if(snapshot(handle->task,pid,&handle->snapshot,pe,me)){xp_process_close(handle);return NULL;}
    *value=handle->snapshot;return handle;
}
int xp_process_recheck(XPProcessHandle *handle,int *pe,int *me) {
    *pe=0;*me=0;
    if(!handle){*pe=EINVAL;return -1;}
    XPProcessSnapshot current;
    if(snapshot(handle->task,handle->snapshot.pid,&current,pe,me))return -1;
    if(memcmp(&handle->snapshot,&current,sizeof(current))){*pe=ESTALE;return -1;}
    return 0;
}

static const struct in_sockinfo *listener_info(const struct socket_info *socket,const XPLoopbackListener *expected) {
    const struct in_sockinfo *ip;
    if(socket->soi_family!=(expected->ipv6?AF_INET6:AF_INET))return NULL;
    if(expected->udp) {
        if(socket->soi_kind!=SOCKINFO_IN || socket->soi_type!=SOCK_DGRAM || socket->soi_protocol!=IPPROTO_UDP)return NULL;
        ip=&socket->soi_proto.pri_in;
    } else {
        if(socket->soi_kind!=SOCKINFO_TCP || socket->soi_type!=SOCK_STREAM || socket->soi_protocol!=IPPROTO_TCP ||
           socket->soi_proto.pri_tcp.tcpsi_state!=TSI_S_LISTEN)return NULL;
        ip=&socket->soi_proto.pri_tcp.tcpsi_ini;
    }
    if(ntohs((uint16_t)ip->insi_lport)!=expected->port || ip->insi_fport!=0)return NULL;
    if(expected->ipv6) {
        if(ip->insi_vflag!=INI_IPV6 || !IN6_IS_ADDR_LOOPBACK(&ip->insi_laddr.ina_6) || !IN6_IS_ADDR_UNSPECIFIED(&ip->insi_faddr.ina_6))return NULL;
    } else {
        if(ip->insi_vflag!=INI_IPV4 || ip->insi_laddr.ina_46.i46a_addr4.s_addr!=htonl(INADDR_LOOPBACK) || ip->insi_faddr.ina_46.i46a_addr4.s_addr!=0)return NULL;
    }
    return ip;
}
static int listener_deadline(uint64_t deadline,int *pe) {
    uint64_t now=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if(now==0 || now>=deadline){*pe=ETIMEDOUT;return -1;}
    return 0;
}
int xp_process_check_listeners(XPProcessHandle *handle,const XPLoopbackListener *expected,uint32_t count,uint64_t deadline,int *pe,int *me) {
    *pe=0;*me=0;
    if(!handle || !expected || count==0 || count>16){*pe=EINVAL;return -1;}
    for(uint32_t i=0;i<count;i++) {
        if(expected[i].port==0 || expected[i].ipv6>1 || expected[i].udp>1){*pe=EINVAL;return -1;}
        for(uint32_t j=0;j<i;j++)if(expected[i].port==expected[j].port && expected[i].ipv6==expected[j].ipv6 && expected[i].udp==expected[j].udp){*pe=EINVAL;return -1;}
    }
    if(listener_deadline(deadline,pe) || xp_process_recheck(handle,pe,me) || listener_deadline(deadline,pe))return -1;
    // One spare slot makes a full/truncated inventory distinguishable from a
    // complete supported inventory. Never silently scan only a process prefix.
    const size_t capacity=8193;
    struct proc_fdinfo *fds=calloc(capacity,sizeof(*fds));
    if(!fds){*pe=ENOMEM;return -1;}
    errno=0;int bytes=proc_pidinfo(handle->snapshot.pid,PROC_PIDLISTFDS,0,fds,(int)(capacity*sizeof(*fds)));
    if(bytes<=0 || bytes%(int)sizeof(*fds)!=0 || (size_t)bytes>=capacity*sizeof(*fds)) {
        *pe=bytes<0?(errno?errno:EIO):EOVERFLOW;free(fds);return -1;
    }
    struct {int fd;uint64_t generation,socket;} matches[16];
    for(uint32_t i=0;i<count;i++)matches[i].fd=-1;
    for(size_t index=0;index<(size_t)bytes/sizeof(*fds);index++) {
        if(listener_deadline(deadline,pe)){free(fds);return -1;}
        if(fds[index].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
        struct socket_fdinfo info={0};errno=0;
        if(proc_pidfdinfo(handle->snapshot.pid,fds[index].proc_fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info))!=sizeof(info)) {
            // An unrelated connection may close while inventory is read. Such
            // an FD proves nothing. Every required listener must still match
            // another complete read and pass its own identity-bound reread.
            continue;
        }
        for(uint32_t i=0;i<count;i++) {
            const struct in_sockinfo *ip=listener_info(&info.psi,&expected[i]);
            if(matches[i].fd<0 && ip) {
                if(ip->insi_gencnt==0 || info.psi.soi_so==0){*pe=ENOTSUP;free(fds);return -1;}
                matches[i].fd=fds[index].proc_fd;matches[i].generation=ip->insi_gencnt;matches[i].socket=info.psi.soi_so;
            }
        }
    }
    free(fds);
    for(uint32_t i=0;i<count;i++) {
        if(listener_deadline(deadline,pe))return -1;
        if(matches[i].fd<0){*pe=ENOENT;return -1;}
        struct socket_fdinfo info={0};errno=0;
        if(proc_pidfdinfo(handle->snapshot.pid,matches[i].fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info))!=sizeof(info)){*pe=errno?errno:EAGAIN;return -1;}
        const struct in_sockinfo *ip=listener_info(&info.psi,&expected[i]);
        if(!ip || ip->insi_gencnt!=matches[i].generation || info.psi.soi_so!=matches[i].socket){*pe=ESTALE;return -1;}
    }
    if(xp_process_recheck(handle,pe,me))return -1;
    return listener_deadline(deadline,pe);
}
void xp_process_close(XPProcessHandle *handle) {
    if(!handle)return;
    if(handle->task!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),handle->task);
    memset(handle,0,sizeof(*handle));free(handle);
}
