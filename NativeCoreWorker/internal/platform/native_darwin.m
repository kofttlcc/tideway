// Darwin framework/libproc read-only producers. No prompt, network settings,
// notification submission, key access, arbitrary executable or foreign PID.
#import <Foundation/Foundation.h>
#import <CoreWLAN/CoreWLAN.h>
#import <CoreLocation/CoreLocation.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <Network/Network.h>
#include "native_darwin.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <mach/mach.h>
#include <bsm/libbsm.h>
#include <sys/socket.h>
#include <arpa/inet.h>
#include <pwd.h>
#include <grp.h>
#include <errno.h>
#include <string.h>

static id jsonValue(id value, unsigned depth, int *error) {
    if(depth>32){*error=EOVERFLOW;return nil;}
    if(!value || value==NSNull.null)return NSNull.null;
    if([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class])return value;
    if([value isKindOfClass:NSData.class]) {
        if([(NSData *)value length]>65536){*error=EOVERFLOW;return nil;}
        return @{@"nativeType":@"CFData",@"base64":[(NSData *)value base64EncodedStringWithOptions:0]};
    }
    if([value isKindOfClass:NSArray.class]) {
        if([(NSArray *)value count]>4096){*error=EOVERFLOW;return nil;}
        NSMutableArray *result=[NSMutableArray array];for(id element in value){id item=jsonValue(element,depth+1,error);if(!item)return nil;[result addObject:item];}return result;
    }
    if([value isKindOfClass:NSDictionary.class]) {
        if([(NSDictionary *)value count]>4096){*error=EOVERFLOW;return nil;}
        NSMutableDictionary *result=[NSMutableDictionary dictionary];for(id key in value){if(![key isKindOfClass:NSString.class]){*error=EINVAL;return nil;}id item=jsonValue(value[key],depth+1,error);if(!item)return nil;result[key]=item;}return result;
    }
    // An unsupported property-list value remains explicit, never a synthetic
    // empty string/null claimed as an observed field.
    return @{@"nativeType":@"unsupportedPropertyListValue",@"class":NSStringFromClass([value class])};
}
static char *encoded(id value, int *error) {
    value=jsonValue(value,0,error);if(!value || ![NSJSONSerialization isValidJSONObject:value]){if(!*error)*error=EINVAL;return NULL;}
    NSError *failure=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingSortedKeys error:&failure];
    if (!data || data.length>1024*1024) {*error=EOVERFLOW;return NULL;}
    char *result=malloc(data.length+1);
    if (!result) {*error=ENOMEM;return NULL;}
    memcpy(result,data.bytes,data.length);result[data.length]=0;return result;
}
static NSDictionary *dictionary(SCDynamicStoreRef store, NSString *key) {
    id value=CFBridgingRelease(SCDynamicStoreCopyValue(store,(__bridge CFStringRef)key));
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
char *xp2_system_facts(int *error) {
    *error=0;
    @autoreleasepool {
        SCDynamicStoreRef store=SCDynamicStoreCreate(NULL,CFSTR("local.tideway.native.readonly"),NULL,NULL);
        if(!store){*error=EIO;return NULL;}
        NSMutableDictionary *result=[NSMutableDictionary dictionary];
        result[@"origin"]=@"SystemConfiguration/CoreWLAN read-only; no permission request";
        NSArray *interfaces=CFBridgingRelease(SCNetworkInterfaceCopyAll());
        if(!interfaces || interfaces.count>256){CFRelease(store);*error=EOVERFLOW;return NULL;}
        NSMutableDictionary *types=[NSMutableDictionary dictionary];
        for(id raw in interfaces){
            SCNetworkInterfaceRef iface=(__bridge SCNetworkInterfaceRef)raw;
            NSString *name=(__bridge NSString *)SCNetworkInterfaceGetBSDName(iface);
            NSString *type=(__bridge NSString *)SCNetworkInterfaceGetInterfaceType(iface);
            if(name && type)types[name]=type;
        }
        result[@"interfaceTypes"]=types;
        NSMutableDictionary *services=[NSMutableDictionary dictionary];
        NSArray *keys=CFBridgingRelease(SCDynamicStoreCopyKeyList(store,CFSTR("State:/Network/Service/.*/(IPv4|IPv6|DNS)")));
        if(!keys || keys.count>1024){CFRelease(store);*error=EOVERFLOW;return NULL;}
        for(NSString *key in keys){NSDictionary *value=dictionary(store,key);if(value)services[key]=value;}
        result[@"services"]=services;
        result[@"global4"]=dictionary(store,@"State:/Network/Global/IPv4") ?: NSNull.null;
        result[@"global6"]=dictionary(store,@"State:/Network/Global/IPv6") ?: NSNull.null;
        NSString *hostname=CFBridgingRelease(SCDynamicStoreCopyLocalHostName(store));
        result[@"localHostname"]=hostname ?: NSNull.null;
        CFRelease(store);
        // The status getter does not request authorization. SSID/BSSID are not
        // read unless the already-granted status permits them.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CLAuthorizationStatus authorization=[CLLocationManager authorizationStatus];
#pragma clang diagnostic pop
        NSString *permission;
        switch(authorization){
            case kCLAuthorizationStatusNotDetermined:permission=@"notDetermined";break;
            case kCLAuthorizationStatusRestricted:permission=@"restricted";break;
            case kCLAuthorizationStatusDenied:permission=@"denied";break;
            case kCLAuthorizationStatusAuthorizedAlways:permission=@"authorizedAlways";break;
            default:permission=@"unknown";break;
        }
        NSMutableDictionary *wifi=[@{@"permission":permission,@"permissionPrompted":@NO} mutableCopy];
        CWInterface *iface=CWWiFiClient.sharedWiFiClient.interface;
        if(!iface){wifi[@"state"]=@"unsupportedNoWiFiInterface";}
        else {
            wifi[@"interface"]=iface.interfaceName ?: NSNull.null;
            wifi[@"power"]=@(iface.powerOn);
            if(authorization==kCLAuthorizationStatusAuthorizedAlways){
                NSString *ssid=iface.ssid,*bssid=iface.bssid;
                wifi[@"state"]=(ssid && bssid) ? @"observed" : @"identityUnavailable";
                wifi[@"ssid"]=ssid ?: NSNull.null;wifi[@"bssid"]=bssid ?: NSNull.null;
            } else {wifi[@"state"]=@"permissionRequired";}
        }
        result[@"wifi"]=wifi;
        return encoded(result,error);
    }
}

// Every monitor is canceled and its documented cancellation callback plus
// serial-queue barrier is joined before this function reports clean ownership.
char *xp2_path_facts(int *error) {
    *error=0;
    @autoreleasepool {
        dispatch_queue_t queue=dispatch_queue_create("local.tideway.native.path",DISPATCH_QUEUE_SERIAL);
        dispatch_semaphore_t first=dispatch_semaphore_create(0),joined=dispatch_semaphore_create(0);
        nw_path_monitor_t monitor=nw_path_monitor_create();
        if(!monitor){*error=ENOMEM;return NULL;}
        __block NSDictionary *snapshot=nil;
        nw_path_monitor_set_update_handler(monitor,^(nw_path_t path){
            NSMutableArray *interfaces=[NSMutableArray array];
            nw_path_enumerate_interfaces(path,^bool(nw_interface_t iface){
                if(interfaces.count>=256)return false;
                const char *name=nw_interface_get_name(iface);
                if(name)[interfaces addObject:@{@"name":@(name),@"index":@(nw_interface_get_index(iface)),@"type":@(nw_interface_get_type(iface))}];
                return true;
            });
            snapshot=@{@"status":@(nw_path_get_status(path)),@"expensive":@(nw_path_is_expensive(path)),
                       @"constrained":@(nw_path_is_constrained(path)),@"interfaces":interfaces,
                       @"costScope":@"observed selected path, not intrinsic cost of every NIC"};
            dispatch_semaphore_signal(first);
        });
        nw_path_monitor_set_cancel_handler(monitor,^{dispatch_semaphore_signal(joined);});
        nw_path_monitor_set_queue(monitor,queue);nw_path_monitor_start(monitor);
        long initial=dispatch_semaphore_wait(first,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC));
        nw_path_monitor_cancel(monitor);
        long stopped=dispatch_semaphore_wait(joined,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC));
        if(stopped){*error=EBUSY;return NULL;} // UNKNOWN, never a fake join
        __block NSDictionary *result;
        dispatch_sync(queue,^{result=[snapshot copy];});
        if(initial || !result){*error=ETIMEDOUT;return NULL;}
        NSMutableDictionary *complete=[result mutableCopy];complete[@"cancelJoined"]=@YES;
        return encoded(complete,error);
    }
}

static int self_snapshot(XP2Owner *owner) {
    audit_token_t token={{0}};mach_msg_type_number_t count=TASK_AUDIT_TOKEN_COUNT;
    kern_return_t result=task_info(mach_task_self(),TASK_AUDIT_TOKEN,(task_info_t)&token,&count);
    if(result!=KERN_SUCCESS || count!=TASK_AUDIT_TOKEN_COUNT)return EPERM;
    struct proc_bsdinfo bsd={0};int pid=getpid();
    if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&bsd,sizeof(bsd))!=sizeof(bsd))return errno ?: ESRCH;
    if(audit_token_to_pid(token)!=pid || audit_token_to_euid(token)!=bsd.pbi_uid)return ESTALE;
    owner->pid=bsd.pbi_pid;owner->uid=bsd.pbi_uid;owner->gid=bsd.pbi_gid;
    owner->start_seconds=bsd.pbi_start_tvsec;owner->start_microseconds=bsd.pbi_start_tvusec;
    owner->execution_version=audit_token_to_pidversion(token);
    if(proc_pidpath_audittoken(&token,owner->path,sizeof(owner->path))<=0)return errno ?: ESRCH;
    return 0;
}
static int match_socket(struct socket_fdinfo *value,int protocol,const char *source,int sport,const char *destination,int dport) {
    struct socket_info *sock=&value->psi;
    const struct in_sockinfo *ip;
    if(protocol==IPPROTO_TCP && sock->soi_kind==SOCKINFO_TCP)ip=&sock->soi_proto.pri_tcp.tcpsi_ini;
    else if(protocol==IPPROTO_UDP && sock->soi_kind==SOCKINFO_IN)ip=&sock->soi_proto.pri_in;
    else return 0;
    if(sock->soi_protocol!=protocol || ntohs((uint16_t)ip->insi_lport)!=sport || ntohs((uint16_t)ip->insi_fport)!=dport)return 0;
    unsigned char s[16]={0},d[16]={0};
    if(sock->soi_family==AF_INET && ip->insi_vflag&INI_IPV4){
        return inet_pton(AF_INET,source,s)==1 && inet_pton(AF_INET,destination,d)==1 &&
            !memcmp(s,&ip->insi_laddr.ina_46.i46a_addr4,4) && !memcmp(d,&ip->insi_faddr.ina_46.i46a_addr4,4);
    }
    if(sock->soi_family==AF_INET6 && ip->insi_vflag&INI_IPV6){
        return inet_pton(AF_INET6,source,s)==1 && inet_pton(AF_INET6,destination,d)==1 &&
            !memcmp(s,&ip->insi_laddr.ina_6,16) && !memcmp(d,&ip->insi_faddr.ina_6,16);
    }
    return 0;
}
int xp2_self_owner(int protocol,const char *source,int sport,const char *destination,int dport,XP2Owner *owner) {
    memset(owner,0,sizeof(*owner));int error=self_snapshot(owner);if(error)return error;
    XP2Owner before=*owner;
    if(sport<=0 || sport>65535 || dport<=0 || dport>65535 || (protocol!=IPPROTO_TCP && protocol!=IPPROTO_UDP))return EINVAL;
    size_t capacity=4097;struct proc_fdinfo *fds=calloc(capacity,sizeof(*fds));if(!fds)return ENOMEM;
    int bytes=proc_pidinfo(getpid(),PROC_PIDLISTFDS,0,fds,(int)(capacity*sizeof(*fds)));
    if(bytes<=0 || bytes%(int)sizeof(*fds) || (size_t)bytes>=capacity*sizeof(*fds)){free(fds);return EOVERFLOW;}
    int found=-1;struct socket_fdinfo match={0};
    for(size_t i=0;i<(size_t)bytes/sizeof(*fds);i++){
        if(fds[i].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
        struct socket_fdinfo current={0};
        if(proc_pidfdinfo(getpid(),fds[i].proc_fd,PROC_PIDFDSOCKETINFO,&current,sizeof(current))!=sizeof(current))continue;
        if(match_socket(&current,protocol,source,sport,destination,dport)){
            if(found>=0){free(fds);return EEXIST;}found=fds[i].proc_fd;match=current;
        }
    }
    free(fds);if(found<0)return ENOENT;
    const struct in_sockinfo *ip=protocol==IPPROTO_TCP?&match.psi.soi_proto.pri_tcp.tcpsi_ini:&match.psi.soi_proto.pri_in;
    if(!ip->insi_gencnt || !match.psi.soi_so)return ENOTSUP;
    struct socket_fdinfo again={0};
    if(proc_pidfdinfo(getpid(),found,PROC_PIDFDSOCKETINFO,&again,sizeof(again))!=sizeof(again))return ESTALE;
    const struct in_sockinfo *ip2=protocol==IPPROTO_TCP?&again.psi.soi_proto.pri_tcp.tcpsi_ini:&again.psi.soi_proto.pri_in;
    if(!match_socket(&again,protocol,source,sport,destination,dport) || ip2->insi_gencnt!=ip->insi_gencnt || again.psi.soi_so!=match.psi.soi_so)return ESTALE;
    XP2Owner after={0};error=self_snapshot(&after);if(error)return error;
    if(memcmp(&before,&after,sizeof(before)))return ESTALE;
    owner->fd=found;owner->socket_generation=ip->insi_gencnt;owner->socket_object=match.psi.soi_so;
    return 0;
}
int xp2_user(const char *username,XP2User *user) {
    memset(user,0,sizeof(*user));struct passwd pwd={0},*result=NULL;
    char buffer[65536];int error=getpwnam_r(username,&pwd,buffer,sizeof(buffer),&result);
    if(error || !result)return error ?: ENOENT;
    if(!pwd.pw_name || !pwd.pw_dir || !pwd.pw_shell || strlen(pwd.pw_name)>=sizeof(user->username) ||
       strlen(pwd.pw_dir)>=sizeof(user->home) || strlen(pwd.pw_shell)>=sizeof(user->shell) || pwd.pw_uid>INT32_MAX || pwd.pw_gid>INT32_MAX)return EOVERFLOW;
    strcpy(user->username,pwd.pw_name);strcpy(user->home,pwd.pw_dir);strcpy(user->shell,pwd.pw_shell);
    user->uid=pwd.pw_uid;user->gid=pwd.pw_gid;user->group_count=1024;
    if(getgrouplist(user->username,user->gid,user->groups,&user->group_count)<0 || user->group_count<0 || user->group_count>1024)return EOVERFLOW;
    return 0;
}
void xp2_free(void *value){free(value);}
