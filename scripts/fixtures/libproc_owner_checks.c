// Deterministic OS-fault tests for the exact candidate C source, included by -I.
// These model libproc responses; actual routing is checked by ProtocolChecks.
#define proc_listpids fixture_listpids
#define proc_pidinfo fixture_pidinfo
#define proc_pidfdinfo fixture_pidfdinfo
#define proc_pidpath_audittoken fixture_path
#define task_name_for_pid fixture_task_name
#define task_info fixture_task_info
#define mach_port_deallocate fixture_deallocate
#define clock_gettime_nsec_np fixture_clock
#define getuid fixture_ruid
#define geteuid fixture_uid
#include "socket_owner.c"
#include <stdio.h>

static int scenario,pid_calls,fd_calls,info_calls,token_calls,opened,closed,path_called;
static uint64_t ticks;
static tideway_socket_query query;
enum { NORMAL,DUP,ZOMBIE,SHARED,MULTIPLE,SOCKET_REUSE,EXEC_CHANGE,UID_CHANGE,TOKEN_DENIED,TASK_DENIED,PATH_DENIED,PID_FULL,FD_FULL,PID_MISALIGNED,FD_MISALIGNED,PID_DENIED,FD_DENIED,SOCKET_DENIED,PID_CHANGED,DEADLINE,REMOTE_MISS,ZERO_GENERATION,ROOT,SETUID,FOREIGN_UID,WRONG_KIND,WRONG_TYPE,WRONG_PROTOCOL,WRONG_FAMILY,LISTENER,GENERATION_REUSE,SOCKET_ZERO };
uid_t fixture_uid(void) {return scenario==ROOT?0:501;}
uid_t fixture_ruid(void) {return scenario==SETUID?502:fixture_uid();}
uint64_t fixture_clock(clockid_t clock) {(void)clock;ticks+=1000;if(scenario==DEADLINE && token_calls)ticks+=SCAN_NS;return ticks;}
int fixture_listpids(uint32_t type,uint32_t uid,void *buffer,int size) {
    (void)type;(void)uid;pid_calls++;
    if(scenario==PID_DENIED){errno=EPERM;return 0;}
    if(scenario==PID_FULL)return size;
    if(scenario==PID_MISALIGNED)return 3;
    pid_t *p=buffer;p[0]=101;p[1]=scenario==PID_CHANGED && pid_calls>1?103:102;return 2*sizeof(*p);
}
int fixture_pidinfo(int pid,int flavor,uint64_t arg,void *buffer,int size) {
    (void)arg;
    if(flavor==PROC_PIDTBSDINFO) {
        struct proc_bsdinfo *bsd=buffer;memset(bsd,0,sizeof(*bsd));bsd->pbi_pid=pid;bsd->pbi_uid=scenario==FOREIGN_UID?502:501;
        if(scenario==ZOMBIE && pid==102)bsd->pbi_status=SZOMB;return sizeof(*bsd);
    }
    if(flavor!=PROC_PIDLISTFDS)return 0;
    if(scenario==FD_FULL)return size;
    if(scenario==FD_MISALIGNED)return 1;
    if(scenario==FD_DENIED){errno=EPERM;return 0;}
    struct proc_fdinfo *fds=buffer;fd_calls++;fds[0].proc_fd=3;fds[0].proc_fdtype=PROX_FDTYPE_SOCKET;
    if(scenario==DUP && pid==101){fds[1]=fds[0];fds[1].proc_fd=4;return 2*sizeof(*fds);}
    return sizeof(*fds);
}
int fixture_pidfdinfo(int pid,int fd,int flavor,void *buffer,int size) {
    (void)fd;(void)flavor;(void)size;info_calls++;
    if(scenario==SOCKET_DENIED){errno=EACCES;return 0;}
    struct socket_fdinfo *info=buffer;memset(info,0,sizeof(*info));struct socket_info *s=&info->psi;
    s->soi_family=AF_INET;s->soi_kind=query.udp?SOCKINFO_IN:SOCKINFO_TCP;s->soi_type=query.udp?SOCK_DGRAM:SOCK_STREAM;s->soi_protocol=query.udp?IPPROTO_UDP:IPPROTO_TCP;s->soi_so=99;
    struct in_sockinfo *ip=query.udp?&s->soi_proto.pri_in:&s->soi_proto.pri_tcp.tcpsi_ini;
    if(!query.udp)s->soi_proto.pri_tcp.tcpsi_state=TSI_S_ESTABLISHED;
    ip->insi_vflag=INI_IPV4;ip->insi_gencnt=7;ip->insi_lport=htons(query.local_port);memcpy(&ip->insi_laddr.ina_46.i46a_addr4,query.local,4);
    if(query.destination && !query.udp){ip->insi_fport=htons(query.remote_port);memcpy(&ip->insi_faddr.ina_46.i46a_addr4,query.remote,4);}
    if(pid==102 && scenario!=SHARED && scenario!=MULTIPLE)ip->insi_lport=htons(query.local_port+1);
    if(pid==102 && scenario==MULTIPLE)s->soi_so=100;
    if(scenario==SOCKET_REUSE && info_calls>1)s->soi_so=100;
    if(scenario==GENERATION_REUSE && info_calls>1)ip->insi_gencnt=8;
    if(scenario==REMOTE_MISS){ip->insi_fport=htons(query.remote_port+1);memcpy(&ip->insi_faddr.ina_46.i46a_addr4,query.remote,4);}
    if(scenario==ZERO_GENERATION)ip->insi_gencnt=0;
    if(scenario==SOCKET_ZERO)s->soi_so=0;
    if(scenario==WRONG_KIND)s->soi_kind=SOCKINFO_UN;
    if(scenario==WRONG_TYPE)s->soi_type=SOCK_RAW;
    if(scenario==WRONG_PROTOCOL)s->soi_protocol=IPPROTO_ICMP;
    if(scenario==WRONG_FAMILY)s->soi_family=AF_UNIX;
    if(scenario==LISTENER && !query.udp)s->soi_proto.pri_tcp.tcpsi_state=TSI_S_LISTEN;
    return sizeof(*info);
}
kern_return_t fixture_task_name(mach_port_name_t port,int pid,mach_port_name_t *task) {(void)port;(void)pid;if(scenario==TASK_DENIED)return KERN_FAILURE;*task=88;opened++;return KERN_SUCCESS;}
kern_return_t fixture_task_info(task_name_t task,task_flavor_t flavor,task_info_t output,mach_msg_type_number_t *count) {
    (void)task;(void)flavor;if(scenario==TOKEN_DENIED)return KERN_FAILURE;token_calls++;
    audit_token_t t={{501,501,501,501,501,101,0,4}};if(scenario==EXEC_CHANGE && path_called)t.val[7]++;if(scenario==UID_CHANGE && path_called)t.val[1]++;
    memcpy(output,&t,sizeof(t));*count=TASK_AUDIT_TOKEN_COUNT;return KERN_SUCCESS;
}
kern_return_t fixture_deallocate(ipc_space_t task,mach_port_name_t name) {(void)task;(void)name;closed++;return KERN_SUCCESS;}
int fixture_path(audit_token_t *token,void *buffer,uint32_t size) {(void)token;(void)size;path_called++;if(scenario==PATH_DENIED){errno=EPERM;return 0;}strcpy(buffer,"/fixture/probe");return 14;}
static int run(int mode,int udp,const char *label,int expected) {
    scenario=mode;pid_calls=fd_calls=info_calls=token_calls=opened=closed=path_called=0;ticks=1000;
    memset(&query,0,sizeof(query));query.udp=udp;query.destination=1;query.local_port=40000;query.remote_port=8080;query.local[0]=127;query.local[3]=1;query.remote[0]=127;query.remote[3]=1;
    char path[4096]={0};uint32_t uid=0;int got=tideway_socket_owner(&query,path,&uid),pass=(got==expected && opened==closed && (got!=1 || (uid==501 && !strcmp(path,"/fixture/probe"))));
    printf("%s %s (%s)\n",pass?"PASS":"FAIL",label,udp?"UDP":"TCP");return !pass;
}
int main(void) {
    int failed=0,count=0;
    struct {int mode;const char *label;int expected;} cases[]={{NORMAL,"unique holder",1},{DUP,"same socket dup FD",1},{ZOMBIE,"zombie does not own live FD",1},{SHARED,"two PIDs shared socket",0},{MULTIPLE,"two PIDs different matching sockets",0},{SOCKET_REUSE,"candidate FD socket replacement",0},{GENERATION_REUSE,"candidate generation replacement",0},{EXEC_CHANGE,"same PID exec version changed",0},{UID_CHANGE,"candidate credential changed",0},{TOKEN_DENIED,"audit token denied",0},{TASK_DENIED,"task name denied",0},{PATH_DENIED,"audit token path denied",0},{PID_FULL,"PID inventory full",0},{FD_FULL,"FD inventory full",0},{PID_MISALIGNED,"PID inventory malformed",0},{FD_MISALIGNED,"FD inventory malformed",0},{PID_DENIED,"PID inventory denied",0},{FD_DENIED,"FD inventory denied",0},{SOCKET_DENIED,"socket read denied",0},{PID_CHANGED,"PID inventory changed",0},{DEADLINE,"deadline after candidate found",0},{REMOTE_MISS,"connected remote mismatch",0},{ZERO_GENERATION,"zero socket generation",0},{SOCKET_ZERO,"zero socket handle",0},{ROOT,"root scope rejected",0},{SETUID,"setuid scope rejected",0},{FOREIGN_UID,"foreign effective UID rejected",0},{WRONG_KIND,"wrong socket union",0},{WRONG_TYPE,"wrong socket type",0},{WRONG_PROTOCOL,"wrong socket protocol",0},{WRONG_FAMILY,"wrong address family",0}};
    for(unsigned i=0;i<sizeof(cases)/sizeof(cases[0]);i++)for(int udp=0;udp<2;udp++){failed+=run(cases[i].mode,udp,cases[i].label,cases[i].expected);count++;}
    failed+=run(LISTENER,0,"TCP listener is not client",0);count++;
    printf("%d checks, %d failures\n",count,failed);return failed?1:0;
}
