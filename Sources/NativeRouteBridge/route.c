#include "NativeRouteBridge.h"
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/sockio.h>
#include <net/route.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <ifaddrs.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <poll.h>
#include <stdio.h>
#include <libproc.h>
#include <sys/proc_info.h>
int xt_owned_utun(int32_t pid,XTUtun *out) {
  if(pid<=0)return EINVAL;
  int n=proc_pidinfo(pid,PROC_PIDLISTFDS,0,NULL,0);if(n<=0||n>1024*1024)return errno?errno:E2BIG;
  struct proc_fdinfo *fds=malloc(n+4096);if(!fds)return ENOMEM;
  int readn=proc_pidinfo(pid,PROC_PIDLISTFDS,0,fds,n+4096);
  if(readn<=0||readn>=n+4096){free(fds);return errno?errno:EAGAIN;}
  int found=0;
  for(int i=0;i<readn/(int)sizeof(*fds);i++)if(fds[i].proc_fdtype==PROX_FDTYPE_SOCKET) {
    struct socket_fdinfo a,b;
    if(proc_pidfdinfo(pid,fds[i].proc_fd,PROC_PIDFDSOCKETINFO,&a,sizeof(a))!=sizeof(a))continue;
    struct kern_ctl_info *k=&a.psi.soi_proto.pri_kern_ctl;
    if(a.psi.soi_kind!=SOCKINFO_KERN_CTL||!k->kcsi_unit||strcmp(k->kcsi_name,"com.apple.net.utun_control"))continue;
    if(proc_pidfdinfo(pid,fds[i].proc_fd,PROC_PIDFDSOCKETINFO,&b,sizeof(b))!=sizeof(b)||a.psi.soi_so!=b.psi.soi_so||memcmp(k,&b.psi.soi_proto.pri_kern_ctl,sizeof(*k))) {free(fds);return EAGAIN;}
    if(found++){free(fds);return EEXIST;}
    memset(out,0,sizeof(*out));out->fd=fds[i].proc_fd;out->unit=k->kcsi_unit;out->socket=a.psi.soi_so;
    snprintf(out->name,sizeof(out->name),"utun%u",k->kcsi_unit-1);out->index=if_nametoindex(out->name);
    if(!out->index||!out->socket){free(fds);return EAGAIN;}
  }
  free(fds);return found?0:ENOENT;
}
static size_t rounded(size_t n) {return n ? (n+3)&~3 : 4;}
static void address(struct sockaddr *sa, int family, char *out, size_t cap) {
  if (!sa) {snprintf(out,cap,"-");return;}
  unsigned char value[16]={0};
  if(sa->sa_family==AF_LINK) {
    struct sockaddr_dl *dl=(void *)sa;
    snprintf(out,cap,"link:%u",dl->sdl_index);return;
  }
  size_t offset=family==AF_INET ? 4:8, width=family==AF_INET ? 4:16;
  if(sa->sa_len>offset) memcpy(value,((char *)sa)+offset,sa->sa_len-offset<width?sa->sa_len-offset:width);
  if(!inet_ntop(family,value,out,(socklen_t)cap)) snprintf(out,cap,"?");
}
int xt_routes(XTRoute *out,uint32_t capacity,uint32_t *count) {
  int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_DUMP,0}; size_t size=0;*count=0;
  if(sysctl(mib,6,NULL,&size,NULL,0)) return errno;
  if(size>16*1024*1024) return E2BIG;
  char *buffer=malloc(size+65536);if(!buffer)return ENOMEM;size+=65536;
  if(sysctl(mib,6,buffer,&size,NULL,0)) {int e=errno;free(buffer);return e;}
  char *end=buffer+size;
  for(char *p=buffer;p<end;) {
    if(end-p<(long)sizeof(struct rt_msghdr)) {free(buffer);return EPROTO;}
    struct rt_msghdr *h=(void *)p;
    if(h->rtm_msglen<sizeof(*h)||p+h->rtm_msglen>end) {free(buffer);return EPROTO;}
    if((h->rtm_flags&(RTF_LLINFO|RTF_WASCLONED))==0) {
      struct sockaddr *a[RTAX_MAX]={0};char *s=p+sizeof(*h);int bad=0;
      for(int i=0;i<RTAX_MAX;i++) if(h->rtm_addrs&(1<<i)) {
        if(s+2>p+h->rtm_msglen) {bad=1;break;}
        a[i]=(void *)s;size_t n=rounded(a[i]->sa_len);
        if(s+n>p+h->rtm_msglen) {bad=1;break;}s+=n;
      }
      if(bad){free(buffer);return EPROTO;}
      int family=a[RTAX_DST]?a[RTAX_DST]->sa_family:0;
      if(family==AF_INET||family==AF_INET6) {
        if(*count>=capacity||h->rtm_msglen>2048) {free(buffer);return E2BIG;}
        XTRoute *r=&out[(*count)++];memset(r,0,sizeof(*r));
        r->flags=h->rtm_flags;r->index=h->rtm_index;r->family=family;
        address(a[RTAX_DST],family,r->destination,sizeof(r->destination));
        address(a[RTAX_GATEWAY],family,r->gateway,sizeof(r->gateway));
        address(a[RTAX_NETMASK],family,r->mask,sizeof(r->mask));
        if(!a[RTAX_NETMASK]) snprintf(r->mask,sizeof(r->mask),"%s",family==AF_INET?"255.255.255.255":"ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
        if_indextoname(r->index,r->interface_name);
        r->length=h->rtm_msglen;memcpy(r->wire,p,r->length);
      }
    }
    p+=h->rtm_msglen;
  }
  free(buffer);return 0;
}
int xt_route_change(const XTRoute *r,int add) {
  if(geteuid()!=0)return EPERM;
  if(r->length<sizeof(struct rt_msghdr)||r->length>2048)return EINVAL;
  unsigned char message[2048];memcpy(message,r->wire,r->length);
  struct rt_msghdr *h=(void *)message;
  if(h->rtm_msglen!=r->length||h->rtm_version!=RTM_VERSION)return EINVAL;
  h->rtm_type=add?RTM_ADD:RTM_DELETE;h->rtm_pid=getpid();h->rtm_seq=arc4random()&0x7fffffff;h->rtm_errno=0;
  if(!add && !(h->rtm_flags & RTF_IFSCOPE)) h->rtm_index = 0;
  h->rtm_flags&=~(RTF_DONE|RTF_WASCLONED);h->rtm_use=0;h->rtm_inits=0;memset(&h->rtm_rmx,0,sizeof(h->rtm_rmx));
  int fd=socket(PF_ROUTE,SOCK_RAW,0);if(fd<0)return errno;
  if(write(fd,message,r->length)!=(ssize_t)r->length){int e=errno;close(fd);return (!add && e==ESRCH)?0:e;}
  struct pollfd poller={fd,POLLIN,0};
  for(int i=0;i<20;i++) {
    if(poll(&poller,1,100)<=0)continue;
    unsigned char reply[4096];ssize_t n=read(fd,reply,sizeof(reply));
    if(n<(ssize_t)sizeof(struct rt_msghdr))continue;
    struct rt_msghdr *a=(void *)reply;
    if(a->rtm_pid==h->rtm_pid&&a->rtm_seq==h->rtm_seq){int e=a->rtm_errno;close(fd);return (!add && e==ESRCH)?0:e;}
  }
  close(fd);return ETIMEDOUT;
}

typedef struct {
  char ifra_name[16];
  struct sockaddr_in6 ifra_addr;
  struct sockaddr_in6 ifra_dstaddr;
  struct sockaddr_in6 ifra_mask;
  int ifra_flags;
  struct {
    double ia6t_expire;
    double ia6t_preferred;
    uint32_t ia6t_vltime;
    uint32_t ia6t_pltime;
  } ifra_lifetime;
} xt_in6_aliasreq;
_Static_assert(sizeof(xt_in6_aliasreq) == 128, "Darwin xt_in6_aliasreq size must equal 128");

int xt_utun_configure(const char *ifname, int32_t mtu) {
  if(geteuid()!=0)return EPERM;
  if(!ifname||!ifname[0]||strlen(ifname)>=IFNAMSIZ||mtu<576||mtu>65535)return EINVAL;
  int fd=socket(AF_INET,SOCK_DGRAM,0);if(fd<0)return errno;
  struct ifreq ifr;memset(&ifr,0,sizeof(ifr));
  snprintf(ifr.ifr_name,sizeof(ifr.ifr_name),"%s",ifname);
  ifr.ifr_mtu=mtu;
  if(ioctl(fd,SIOCSIFMTU,&ifr)!=0){int e=errno;close(fd);return e;}
  memset(&ifr,0,sizeof(ifr));
  snprintf(ifr.ifr_name,sizeof(ifr.ifr_name),"%s",ifname);
  if(ioctl(fd,SIOCGIFFLAGS,&ifr)!=0){int e=errno;close(fd);return e;}
  ifr.ifr_flags|=IFF_UP;
  if(ioctl(fd,SIOCSIFFLAGS,&ifr)!=0){int e=errno;close(fd);return e;}
  close(fd);return 0;
}

int xt_utun_add_ipv4(const char *ifname, const char *addr, const char *mask) {
  if(geteuid()!=0)return EPERM;
  if(!ifname||!ifname[0]||strlen(ifname)>=IFNAMSIZ||!addr||!mask)return EINVAL;
  struct in_addr in_a,in_m;
  if(inet_pton(AF_INET,addr,&in_a)!=1||inet_pton(AF_INET,mask,&in_m)!=1)return EINVAL;
  struct ifaliasreq ifra;memset(&ifra,0,sizeof(ifra));
  snprintf(ifra.ifra_name,sizeof(ifra.ifra_name),"%s",ifname);
  struct sockaddr_in sa_a={0},sa_m={0};
  sa_a.sin_len=sizeof(sa_a);sa_a.sin_family=AF_INET;sa_a.sin_addr=in_a;
  sa_m.sin_len=sizeof(sa_m);sa_m.sin_family=AF_INET;sa_m.sin_addr=in_m;
  memcpy(&ifra.ifra_addr,&sa_a,sizeof(sa_a));
  memcpy(&ifra.ifra_broadaddr,&sa_a,sizeof(sa_a));
  memcpy(&ifra.ifra_mask,&sa_m,sizeof(sa_m));
  int fd=socket(AF_INET,SOCK_DGRAM,0);if(fd<0)return errno;
  int rc=ioctl(fd,SIOCAIFADDR,&ifra);
  int e=(rc==0)?0:errno;
  close(fd);return e;
}

int xt_utun_add_ipv6(const char *ifname, const char *addr, const char *mask, int prefix_len) {
  if(geteuid()!=0)return EPERM;
  if(!ifname||!ifname[0]||strlen(ifname)>=IFNAMSIZ||!addr||!mask||prefix_len<0||prefix_len>128)return EINVAL;
  struct in6_addr in6_a,in6_m;
  if(inet_pton(AF_INET6,addr,&in6_a)!=1||inet_pton(AF_INET6,mask,&in6_m)!=1)return EINVAL;
  xt_in6_aliasreq ifra;memset(&ifra,0,sizeof(ifra));
  snprintf(ifra.ifra_name,sizeof(ifra.ifra_name),"%s",ifname);
  ifra.ifra_addr.sin6_len=sizeof(struct sockaddr_in6);
  ifra.ifra_addr.sin6_family=AF_INET6;
  ifra.ifra_addr.sin6_addr=in6_a;
  ifra.ifra_mask.sin6_len=sizeof(struct sockaddr_in6);
  ifra.ifra_mask.sin6_family=AF_INET6;
  ifra.ifra_mask.sin6_addr=in6_m;
  if(prefix_len==128) {
    struct in6_addr next=in6_a;
    for(int i=15;i>=0;i--){if(++next.s6_addr[i]!=0)break;}
    ifra.ifra_dstaddr.sin6_len=sizeof(struct sockaddr_in6);
    ifra.ifra_dstaddr.sin6_family=AF_INET6;
    ifra.ifra_dstaddr.sin6_addr=next;
  }
  ifra.ifra_flags=0x0020|0x0400; /* IN6_IFF_NODAD | IN6_IFF_SECURED */
  ifra.ifra_lifetime.ia6t_vltime=0xffffffffU;
  ifra.ifra_lifetime.ia6t_pltime=0xffffffffU;
  int fd=socket(AF_INET6,SOCK_DGRAM,0);if(fd<0)return errno;
  int rc=ioctl(fd,0x8080691aUL,&ifra);
  int e=(rc==0)?0:errno;
  close(fd);return e;
}

int xt_route_prefix_change(int family, const char *dst, const char *mask, const char *gateway, uint16_t ifindex, int ifscope, int add) {
  if(geteuid()!=0)return EPERM;
  if((family!=AF_INET&&family!=AF_INET6)||!dst||!mask||!gateway)return EINVAL;
  unsigned char message[1024];memset(message,0,sizeof(message));
  struct rt_msghdr *h=(struct rt_msghdr *)message;
  h->rtm_version=RTM_VERSION;
  h->rtm_type=add?RTM_ADD:RTM_DELETE;
  h->rtm_flags=RTF_STATIC|RTF_GATEWAY|(add?RTF_UP:0)|((add&&ifscope)?RTF_IFSCOPE:0);
  h->rtm_index=(add&&ifscope)?ifindex:0;
  h->rtm_addrs=RTA_DST|RTA_GATEWAY|RTA_NETMASK;
  h->rtm_pid=getpid();
  h->rtm_seq=arc4random()&0x7fffffff;
  size_t off=sizeof(struct rt_msghdr);
  const char *inputs[3]={dst,gateway,mask};
  if(family==AF_INET) {
    for(int i=0;i<3;i++) {
      struct sockaddr_in sa={0};
      if(inet_pton(AF_INET,inputs[i],&sa.sin_addr)!=1)return EINVAL;
      sa.sin_len=sizeof(sa);sa.sin_family=AF_INET;
      size_t rlen=rounded(sizeof(sa));
      if(off+rlen>sizeof(message))return EINVAL;
      memcpy(message+off,&sa,sizeof(sa));off+=rlen;
    }
  } else {
    for(int i=0;i<3;i++) {
      struct sockaddr_in6 sa={0};
      if(inet_pton(AF_INET6,inputs[i],&sa.sin6_addr)!=1)return EINVAL;
      sa.sin6_len=sizeof(sa);sa.sin6_family=AF_INET6;
      size_t rlen=rounded(sizeof(sa));
      if(off+rlen>sizeof(message))return EINVAL;
      memcpy(message+off,&sa,sizeof(sa));off+=rlen;
    }
  }
  h->rtm_msglen=(u_short)off;
  int fd=socket(PF_ROUTE,SOCK_RAW,0);if(fd<0)return errno;
  if(write(fd,message,off)!=(ssize_t)off){int e=errno;close(fd);return (!add&&e==ESRCH)?0:e;}
  struct pollfd poller={fd,POLLIN,0};
  for(int i=0;i<20;i++) {
    if(poll(&poller,1,100)<=0)continue;
    unsigned char reply[4096];ssize_t n=read(fd,reply,sizeof(reply));
    if(n<(ssize_t)sizeof(struct rt_msghdr))continue;
    struct rt_msghdr *a=(void *)reply;
    if(a->rtm_pid==h->rtm_pid&&a->rtm_seq==h->rtm_seq){int e=a->rtm_errno;close(fd);return (!add&&e==ESRCH)?0:e;}
  }
  close(fd);return ETIMEDOUT;
}

int xt_utun_inspect(const char *ifname, XTUtunState *out) {
  if(!ifname||!ifname[0]||strlen(ifname)>=IFNAMSIZ||!out)return EINVAL;
  memset(out,0,sizeof(*out));
  unsigned int idx=if_nametoindex(ifname);
  if(idx==0)return ENXIO;
  out->index=(uint32_t)idx;
  int fd=socket(AF_INET,SOCK_DGRAM,0);
  if(fd<0)return errno?errno:EIO;
  struct ifreq ifr;
  memset(&ifr,0,sizeof(ifr));
  snprintf(ifr.ifr_name,sizeof(ifr.ifr_name),"%s",ifname);
  if(ioctl(fd,SIOCGIFFLAGS,&ifr)!=0){int e=errno;close(fd);return e?e:ENXIO;}
  out->flags=(uint32_t)(uint16_t)ifr.ifr_flags;
  memset(&ifr,0,sizeof(ifr));
  snprintf(ifr.ifr_name,sizeof(ifr.ifr_name),"%s",ifname);
  if(ioctl(fd,SIOCGIFMTU,&ifr)!=0){int e=errno;close(fd);return e?e:ENXIO;}
  out->mtu=(int32_t)ifr.ifr_mtu;
  close(fd);
  struct ifaddrs *ifap=NULL;
  if(getifaddrs(&ifap)!=0)return errno?errno:EIO;
  for(struct ifaddrs *cur=ifap;cur!=NULL;cur=cur->ifa_next) {
    if(!cur->ifa_name||strcmp(cur->ifa_name,ifname)!=0||!cur->ifa_addr)continue;
    if(cur->ifa_addr->sa_family==AF_INET) {
      if(out->ipv4_count<8) {
        struct sockaddr_in *sin=(struct sockaddr_in *)cur->ifa_addr;
        char buf[64]={0};
        if(inet_ntop(AF_INET,&sin->sin_addr,buf,sizeof(buf))) {
          snprintf(out->ipv4_addrs[out->ipv4_count],sizeof(out->ipv4_addrs[0]),"%s",buf);
          out->ipv4_count++;
        }
      }
    } else if(cur->ifa_addr->sa_family==AF_INET6) {
      if(out->ipv6_count<8) {
        struct sockaddr_in6 *sin6=(struct sockaddr_in6 *)cur->ifa_addr;
        struct in6_addr addr6=sin6->sin6_addr;
        if(IN6_IS_ADDR_LINKLOCAL(&addr6)||IN6_IS_ADDR_MC_LINKLOCAL(&addr6)) {
          addr6.s6_addr[2]=0;
          addr6.s6_addr[3]=0;
        }
        char buf[64]={0};
        if(inet_ntop(AF_INET6,&addr6,buf,sizeof(buf))) {
          snprintf(out->ipv6_addrs[out->ipv6_count],sizeof(out->ipv6_addrs[0]),"%s",buf);
          out->ipv6_count++;
        }
      }
    }
  }
  freeifaddrs(ifap);
  return 0;
}
