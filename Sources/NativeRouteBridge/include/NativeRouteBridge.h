#include <stdint.h>
#include <stddef.h>
typedef struct {
  uint32_t flags; uint16_t index; uint16_t family;
  char destination[64], gateway[128], mask[64], interface_name[32];
  uint32_t length; unsigned char wire[2048];
} XTRoute;
int xt_routes(XTRoute *out, uint32_t capacity, uint32_t *count);
int xt_route_change(const XTRoute *route, int add);
int xt_utun_configure(const char *ifname, int32_t mtu);
int xt_utun_add_ipv4(const char *ifname, const char *addr, const char *mask);
int xt_utun_add_ipv6(const char *ifname, const char *addr, const char *mask, int prefix_len);
int xt_route_prefix_change(int family, const char *dst, const char *mask, const char *gateway, uint16_t ifindex, int ifscope, int add);
typedef struct { int32_t fd; uint32_t unit, index; uint64_t socket; char name[32]; } XTUtun;
int xt_owned_utun(int32_t pid, XTUtun *out);
typedef struct {
  uint32_t index;
  uint32_t flags;
  int32_t mtu;
  uint32_t ipv4_count;
  char ipv4_addrs[8][64];
  uint32_t ipv6_count;
  char ipv6_addrs[8][64];
} XTUtunState;
int xt_utun_inspect(const char *ifname, XTUtunState *out);
