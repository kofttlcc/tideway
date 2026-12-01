"""Exact missing platform/consumer bridges, bounded production sources."""
from common import *
from acquire import metadata,acquire_files
FILES={
 'wireguard':['device/timers.go','device/peer.go','device/noise-types.go','device/noise-protocol.go','device/noise-helpers.go'],
 'sing-box':['protocol/bridge/backend.go','route/neighbor_resolver_darwin.go','route/neighbor_resolver_hostname.go','route/neighbor_resolver_lease.go','route/neighbor_resolver_parse.go','route/neighbor_resolver_platform.go','route/neighbor_resolver_stub.go','route/neighbor_table_darwin.go','dns/transport_adapter.go','dns/transport/local/local_neighbor.go','protocol/bridge/pf_darwin.go','protocol/bridge/route_darwin.go','protocol/bridge/rules_darwin.go'],
 'tailscale':['derp/derpserver/derpserver.go','derp/derpserver/derpserver_default.go','derp/derpserver/derpserver_linux.go','derp/derpserver/handler.go','net/stun/stun.go'],
 'dhcp':['dhcpv4/nclient4/client.go','dhcpv4/nclient4/conn_unix.go','dhcpv4/nclient4/ipv4.go','dhcpv4/nclient4/lease.go'],
 'gliderssh':['session.go','tcpip.go','server.go','ssh.go']}
def main():
 metadata()
 for repo,paths in FILES.items():acquire_files(repo,paths)
if __name__=='__main__':main()
