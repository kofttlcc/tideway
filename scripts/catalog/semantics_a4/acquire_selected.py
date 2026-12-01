"""Explicit ready source packages for parent/readonly reviewers."""
from common import *
from acquire import acquire_files
FILES={
 'net':['http2/server.go','http2/server_common.go','http2/server_wrap.go','http2/clientconn.go','http2/transport.go','http2/transport_common.go','http2/transport_wrap.go','http2/config.go','http2/config_go125.go','http2/config_go126.go','http2/http2.go','http2/h2c/h2c.go'],
 'sing':['common/auth/context.go','common/uot/client.go','common/uot/conn.go','common/uot/protocol.go','common/ntp/time_unix.go'],
 'anytls':['service.go'],
 'shadowtls':['service.go','v1_server.go','v2_server.go','v3_server.go'],
 'quic':['hysteria/service.go','hysteria/service_packet.go','hysteria2/service.go','hysteria2/service_packet.go','tuic/service.go','tuic/service_packet.go'],
 'vmess':['service.go','vless/service.go'],
 'shadowsocks':['shadowaead/service_multi.go','shadowaead_2022/service_multi.go','shadowaead_2022/relay.go'],
 'snell':['snellv4/client.go','snellv5/server.go','snellv6/server.go','snellv6/client.go'],
 'sing-box':['service/ccm/service_usage.go','service/ocm/service_usage.go','service/ocm/service_websocket.go','adapter/outbound/adapter.go','protocol/naive/quic/inbound_init.go'],
 'openvpn':['go.mod','options.go','options_validation.go','control_wrap.go','control_channel.go','proto/packet.go','proto/connection.go','proto/session.go','client.go','client_session_tls.go','server.go','server_tls.go','server_session.go','push_options.go','pull_options.go','route_options.go','client_control.go','server_negotiation.go'],
 'openconnect':['go.mod','options.go','client.go','material.go','auth_form.go','anyconnect_form.go','f5_form.go','fortinet_form.go','gp_form.go','nc_form.go','pulse_form.go','nc_tncc.go','nc_tncc_wrapper_unix.go','nc_tncc_wrapper_other.go','nc_auth.go'],
 'bine':['go.mod','tor/tor.go','process/process.go','control/cmd_conf.go','control/keyval.go','control/conn.go'],
 'wireguard':['go.mod','device/uapi.go','device/allowedips.go','device/send.go','device/receive.go','conn/bind_std.go']}
def main():
 missing=[]
 for repo,paths in FILES.items():
  index={x['path'] for x in read(tree_path(repo))['tree'] if x['type']=='blob'}
  ready=[p for p in paths if p in index];missing.extend({'repository':repo,'path':p,'reason':'not present in exact fixed tree; no guessed remote download'} for p in paths if p not in index)
  acquire_files(repo,ready)
 save(EVIDENCE/'selection-gaps.json',{'missing_selected_paths':missing,'policy':'Exact tree is authoritative; inspect alternate production names before next acquisition'})
 print('Selected source acquisition complete; missing exact paths:',missing)
if __name__=='__main__':main()
