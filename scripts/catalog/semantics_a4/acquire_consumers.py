"""Remaining exact, fixed production consumers; no core/resource execution."""
from acquire import acquire_files
FILES={
 'sing':['common/uot/conn.go','common/uot/lazy.go','common/json/badoption/duration.go'],
 'quic':['hysteria2/client.go','hysteria2/salamander.go','hysteria2/gecko.go','congestion_meta1/cubic_sender.go','congestion_meta2/bbr_sender.go','hysteria/protocol.go','hysteria2/internal/protocol/http.go'],
 'vmess':['vless/constant.go','vless/vision.go','vless/protocol.go','protocol.go'],
 'snell':['snellv4/'+p+'.go' for p in ['record','packet','reuse']]+['snellv5/'+p+'.go' for p in ['record','packet','reuse']]+['snellv6/'+p+'.go' for p in ['handshake','record','shaped','profile','salt','mixing','mode','packet','reuse']],
 'sing-box':['adapter/upstream.go','adapter/upstream_legacy.go','adapter/security.go','route/neighbor.go','route/neighbor_stub.go','route/rule.go'],
 'quic-go':['connection.go','internal/ackhandler/sent_packet_handler.go','http3/server.go'],
 'gliderssh':['streamlocal.go','streamlocal_nosock.go','streamlocal_sock.go'],
 'wireguard':['conn/conn.go','conn/controlfns.go','conn/controlfns_unix.go','conn/default.go','conn/msgx_darwin.go','conn/mark_default.go','conn/features_default.go','conn/gso_default.go','conn/sticky_default.go'],
 'openvpn':['client_supervisor.go','data_codec_static.go','server_listener.go','udp_predecrypt.go','control_stream.go','control_directives.go'],
 'openconnect':['anyconnect_auth.go','f5_auth.go','fortinet_auth.go','gp_auth.go','pulse_auth.go'],
}
if __name__=='__main__':
 from common import read,tree_path,production,EVIDENCE,save
 gaps=[]
 for repo,paths in FILES.items():
  tree={r['path'] for r in read(tree_path(repo))['tree'] if r['type']=='blob'}
  selected=[p for p in paths if p in tree and production(p)]
  gaps.extend({'repository':repo,'path':p} for p in paths if p not in selected)
  if selected:acquire_files(repo,selected)
 save(EVIDENCE/'consumer-selection-gaps.json',{'missing':gaps})
