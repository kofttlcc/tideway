#!/usr/bin/env python3
"""Build concise C/O indexes, CLI and backend/source review companions offline."""
import collections
import json
import pathlib
import re
from acquire import ROOT,CANDIDATE,EVIDENCE,digest,encode

DOMAINS=['log','dns','ntp','certificate','certificate_providers','http_clients','network_namespaces',
         'inbounds','outbounds','endpoints','route','services','experimental']

def source(path,line,commit):
    return {'path':path,'line':line,'url':'https://github.com/SagerNet/sing-box/blob/'+commit+'/'+path+'#L'+str(line),
            'sha256':digest((CANDIDATE/'upstream'/path).read_bytes())}

def main():
    c=json.loads((CANDIDATE/'catalog.json').read_text());commit=c['commit']
    probes=json.loads(sorted(EVIDENCE.glob('probes-*.json'))[-1].read_text())
    ast=json.loads((EVIDENCE/'go-ast.json').read_text())
    # IDs resolve into the complete occurrence catalog. C15/C16 overlap the roots.
    fields=[r for r in c['entries'] if r['kind']=='field']+c['source_omitted_occurrences']
    index={'commit':commit,'catalog_sha256':digest((CANDIDATE/'catalog.json').read_bytes()),'C':{},'counts':c['stats'],
       'type_families':c['schema_types'],'M_denominator_note':'source candidates and known conditional evidence; semantic per-field M and runtime not certified',
       'gui':'unimplemented v3; proposed structured entry and operations are per occurrence',
       'core_check':'unverified','runtime':'unverified'}
    for i,domain in enumerate(DOMAINS,1):
        rows=[r for r in fields if r['json_pointer_pattern']=='/'+domain or r['json_pointer_pattern'].startswith('/'+domain+'/')]
        index['C']['C%02d'%i]={'domain':domain,'occurrence_ids':[r['id'] for r in rows],'count':len(rows),
            'schema_count':sum(r['kind']=='field' for r in rows),'source_only_count':sum(r['kind']=='source_omitted_field' for r in rows),
            'GUI':'unverified','runtime':'unverified'}
    index['C']['C14']={'domain':'$schema and document layer','occurrence_ids':[r['id'] for r in fields if r['json_pointer_pattern']=='/$schema'],
       'document_contract':'S0-B/S1; omission/value/null/order/comments/paths remain separate from core format',
       'GUI':'unverified','runtime':'not applicable to editor metadata'}
    shared=('ListenOptions','DialerOptions','ServerOptions','TLSOptions','HTTPClient','HTTP2Options','MultiplexOptions','V2RayTransport','QUICOptions','UDPOverTCPOptions','ECHOptions','RealityOptions','ACMEOptions','ACMEDNS01')
    shared_rows=[r for r in fields if any(any(s in typ for s in shared) for typ in r.get('source_type_context',[])) or
                 any(any(s in c['source_fields'].get(sid,{}).get('owner','') for s in shared) for sid in r['source_fields'])]
    index['C']['C15']={'domain':'shared/embedded fields','occurrence_ids':[r['id'] for r in shared_rows],'count':len(shared_rows),'overlaps_roots':True}
    tun_rows=[r for r in fields if any(b.get('at')=='/inbounds/*' and b.get('discriminators',{}).get('type')=='tun' for b in r['type_branches'])]
    index['C']['C16']={'domain':'TUN/platform fields','occurrence_ids':[r['id'] for r in tun_rows],'count':len(tun_rows),'overlaps_roots':True,
                     'adapter_evidence_file':'platform-backends.json'}
    (CANDIDATE/'catalog-index.json').write_bytes(encode(index))
    # The help receipt is authoritative for binary exposure; source defines effects.
    cli=[]
    effects={
      'check':('configuration files/directories/stdin','exit status and error diagnostic','constructs box.New then Close; may initialize/read referenced resources','not executed'),
      'format':('configuration files/directories/stdin','JSON formatted stdout; --write overwrites input','uses Omitempty/WithComments; normalized output is not lossless source round-trip','52 synthetic stdin parse probes only'),
      'merge':('configuration files/directories + output path','merged JSON output file','reads referenced resource files including private key paths; protected scope blocks execution','not executed'),
      'schema':('no positional arguments; --output optional','JSON Schema stdout/file','does not validate execution or prove all source-supported fields','executed to stdout'),
      'rule-set compile':('source JSON path or stdin; --output','SRS binary file (<name>.srs by default)','creates output and may remove failed output; requires exclusive self-owned output for later tests','help only'),
      'rule-set convert':('AdGuard filter path/stdin; --type adguard; --output','SRS output file','local conversion writes output; not proxy routing proof','help only'),
      'rule-set decompile':('SRS path/stdin; --output','source JSON output file (<name>.json by default)','writes derived source; not necessarily byte reversal','help only'),
      'rule-set format':('source JSON path/stdin','formatted source stdout; --write overwrites','transformation needs explicit user action; preserve original source','help only'),
      'rule-set match':('rule-set path/stdin and IP/domain; --format source|binary','matched rule diagnostics via stderr println','constructs headless rules and matches supplied metadata locally; not DNS/routing end-to-end test','help only'),
      'rule-set merge':('rule-set files/directories and output path','merged JSON output file','sorts input paths; chooses greatest version; merge semantics require source conflict preview','help only'),
      'rule-set upgrade':('source path/stdin','upgraded JSON stdout; --write overwrites','code upgrades v1; other versions report already up-to-date, not arbitrary upgrade support','help only'),
      'generate rand':('length; --base64 or --hex','random bytes or encoded string','bounded output and sensitivity must be decided by user workflow','help only'),
      'generate uuid':('no positional arguments','UUID string stdout','available configuration utility','help only'),
      'generate tls-keypair':('server_name; --months default 1','private/public PEM stdout','private-key generation/output prohibited by current protected scope','help only; blocked action'),
      'generate ech-keypair':('plain_server_name','ECH config and private ECH material stdout','private-key generation/output prohibited by current protected scope','help only; blocked action'),
      'generate vapid-keypair':('no positional arguments','public/private Base64url stdout','private-key generation/output prohibited by current protected scope','help only; blocked action'),
      'generate wg-keypair':('no positional arguments','private/public base64 stdout','private-key generation/output prohibited by current protected scope','help only; blocked action'),
      'generate reality-keypair':('no positional arguments','private/public RawURL Base64 stdout','private-key generation/output prohibited by current protected scope','help only; blocked action')}
    files=list((CANDIDATE/'upstream/cmd/sing-box').glob('*.go'))
    for name,(input_,output,effect,status) in effects.items():
        label='candidate.'+name.replace(' ','.')+'.help';help_row=next(r for r in probes['probes'] if r['label']==label)
        word=name.rsplit(' ',1)[-1];sources=[]
        for f in files:
            lines=f.read_text().splitlines()
            for i,line in enumerate(lines):
                if re.search(r'Use:\s*"'+re.escape(word)+r'(?:[ <\[])',line) or re.search(r'Use:\s*"'+re.escape(word)+r'"',line):
                    # Filter similarly named top-level/rule-set declarations.
                    family='rule_set' if name.startswith('rule-set ') else 'generate' if name.startswith('generate ') else None
                    if family and family not in f.name:continue
                    if not family and any(k in f.name for k in ('rule_set','generate')):continue
                    sources.append(source(f.relative_to(CANDIDATE/'upstream').as_posix(),i+1,commit))
        cli.append({'command':name,'input':input_,'output':output,'effect':effect,'executed':status,
          'help_probe':label,'help':help_row['stdout'],'source':sources,'GUI':'unimplemented',
          'entry':'diagnostics / core tools / '+name,'run_result':'unverified except stated static probes'})
    proto=(CANDIDATE/'upstream/daemon/started_service.proto').read_text().splitlines()
    rpc=[]
    for i,line in enumerate(proto):
        m=re.search(r'rpc (\w+)\(([^)]+)\) returns\s*\(([^)]+)\)',line)
        if m:rpc.append({'method':m[1],'input':m[2],'output':m[3],'stream': 'stream' in line,
          'source':source('daemon/started_service.proto',i+1,commit),'runtime':'unverified','GUI':'unverified',
          'scope_note':'expose only product-authorized configuration/control flows; arbitrary remote host/file operations are outside O01-O07'})
    rest=[]
    for f in sorted((CANDIDATE/'upstream/experimental/clashapi').glob('*.go')):
        for i,line in enumerate(f.read_text().splitlines()):
            m=re.search(r'\br\.(Get|Post|Put|Delete|Route)\("([^"]+)"',line)
            if m:rest.append({'local_route_fragment':m[2],'method':m[1],'parent_route_resolution':'source router nesting; not flattening fragment into full URL',
                             'source':source(f.relative_to(CANDIDATE/'upstream').as_posix(),i+1,commit),'runtime':'unverified'})
    operations={
      'O01':{'evidence':'actual identity/help/schema/Go build receipts','adapter':'proposed v3-s0-a-platform-1; not implemented'},
      'O02':{'entry':'run/stop/restart/apply/cancel/recover','source':source('cmd/sing-box/cmd_run.go',1,commit),'state':'not executed; product lifecycle requires separate validation'},
      'O03':{'command_count':len(cli),'commands':[r['command'] for r in cli],'state':'inventory completed; GUI and actual command workflows unverified'},
      'O04':{'protocol':'StartedService + Clash API source inventory; change/readback needed','rpc_methods':len(rpc),'state':'runtime unverified'},
      'O05':{'observability':'proto streams + Clash routes; availability dependent on service/build/auth/platform','state':'runtime unverified'},
      'O06':{'entry':'candidate verify/diff/switch/rollback','state':'candidate acquisition/identity done; product switch/rollback unverified'},
      'O07':{'entry':'native documents, inputs/working directory, resource files/URLs, source merge, backup/restore','state':'source inventory done; S1 document and runtime workflows unverified'}}
    (CANDIDATE/'cli-inventory.json').write_bytes(encode({'commit':commit,'global_help_probe':'candidate.help','commands':cli,
      'O':operations,'started_service_rpc':rpc,'clash_route_fragments':rest,'key_generation_executed':False,'proxy_run':False}))
    # Bind proposal to exact upstream interface signatures, never certify a build.
    pf=next(f for f in ast['files'] if f['path']=='experimental/libbox/platform.go')
    iface=next(t for t in pf['types'] if t['name']=='PlatformInterface')
    methods=[{'name':f['names'][0],'signature':f['type'],'source':source(pf['path'],f['line'],commit),
              'implementation':'unimplemented','runtime':'unverified',
              'protected_scope':'no private material read; declaration only' if 'HostKey' in f['names'][0] else 'normal later platform package'} for f in iface['fields']]
    gaps=[
      ('interface_network_selection','network_strategy/network_type/fallback + auto_detect_interface','StartDefaultInterfaceMonitor/GetInterfaces/AutoDetectInterfaceControl','docs/configuration/shared/dial.md',201),
      ('wifi_cost_constraints','SSID/BSSID, expensive/constrained interface matching','ReadWIFIState/GetInterfaces','docs/configuration/route/rule.md',1),
      ('tun_native_takeover','fd, addresses/routes/DNS plus include/exclude/platform proxy','OpenTun/UnderNetworkExtension/IncludeAllNetworks','docs/configuration/inbound/tun.md',501),
      ('neighbor_bridge','neighbor matching and bridge platform sessions','StartNeighborMonitor/CreateBridge','experimental/libbox/platform.go',5),
      ('local_dns','platform DNS and cache coherence','LocalDNSTransport/ClearDNSCache','experimental/libbox/dns.go',1),
      ('process_owner','native TCP/UDP physical tuple and owner attribution','FindConnectionOwner','common/process/searcher_darwin_shared.go',77),
      ('notifications','service/core notification lifecycle','SendNotification/CancelNotification','experimental/libbox/platform.go',5),
      ('usbip_dynamic','client provides devices and status via API','ProvideUSBDevices stream','docs/configuration/service/usbip-server.md',43),
      ('ssh_taildrop','Tailscale optional shell/user/file workflows','UsePlatformShell/LookupUser/ReadSystemSSHHostKey','experimental/libbox/platform.go',5)]
    gap_rows=[{'id':name,'fields_or_function':what,'binding':binding,'source':source(path,line,commit),
       'status':'unverified; platform integration pending','U_excluded':False} for name,what,binding,path,line in gaps]
    platform={'commit':commit,'proposed_adapter_version':'v3-s0-a-platform-1','adapter_implemented':False,
      'upstream_contract':source('experimental/libbox/platform.go',5,commit),'methods':methods,'gaps':gap_rows,
      'recommended_S4_spike':'fixed-version official libbox plus native platform implementation; verify bindings before product backend choice/switch',
      'execution_responsibility':'one active core backend per profile; retain executable for candidate/static tooling and backend comparison',
      'executable':{'actual_probe':'1.14.2 darwin/arm64 CGO binary','platform_callbacks':'not wired into this App; GUI-only platform options remain pending',
                    'apple_tls_http':'native darwin&&cgo implementation exists, not inherently libbox-only',
                    'source':[source('common/tls/apple_client.go',1,commit),source('common/httpclient/apple_transport_darwin.go',1,commit)]},
      'libbox':{'source_contract':'fixed in platform.go/service.go/tun.go','compiled':'unverified','Swift_binding':'unverified','signing':'later package; not S0 gate'},
      'conditional_choices':[
        {'choice':'TLS engine windows','M':False,'reason':'windows source platform; preserve U enum','source':source('common/tls/windows_client.go',1,commit)},
        {'choice':'TLS engine apple / HTTP engine apple','M':'conditional','requirements':['darwin','cgo'],
         'source':source('docs/configuration/shared/http-client.md',32,commit),'unsupported_under_http_apple':['version','disable_version_fallback','HTTP2/QUIC fields','tls.engine/alpn/disable_sni/cipher_suites/curve_preferences','client certificates/keys','fragment/record_fragment/kernel/ECH/uTLS/Reality']},
        {'choice':'TUN route_address_set','M':'conditional','reason':'Linux nftables mode AND alternate CLI/Apple route mode; never exclude field based on one Linux paragraph','source':source('docs/configuration/inbound/tun.md',501,commit)},
        {'choice':'USBIP default exporting','M':'conditional','requirements':['darwin','cgo','elevated privilege','SIP disabled according to fixed doc'],
         'action':'blocked by current scope; no SIP changes performed','source':source('docs/configuration/service/usbip-server.md',13,commit)},
        {'choice':'v2ray_api / full gRPC / embedded Tor','B':'reported tags absent in both builds','requirements':['with_v2ray_api','with_grpc','with_embedded_tor'],
         'reason':'retain U/M source branches; lite gRPC and external Tor are separate source paths','source':source('docs/installation/build-from-source.md',1,commit)}],
      'M_field_counts':{k:v for k,v in c['stats'].items() if 'schema_fields_M' in k or k=='cross_platform_schema_fields'},
      'M_note':'fixed docs/constructor evidence vs source inference are separate; inferred fields M=null, mac_candidate=true; no GUI/check/runtime claims'}
    (CANDIDATE/'platform-backends.json').write_bytes(encode(platform))
    sing_commit=json.loads((CANDIDATE/'dependency/sing-tree.json').read_text())['sha']
    patches={'candidate_commit':commit,'product_manifest_sha256':digest((ROOT/'Vendor/product-core.json').read_bytes()),
      'candidate_dependency_sing_commit':sing_commit,'patches_applied':False,'runtime_regression_executed':False,
      'UDP':{'old_patch':'Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch',
        'source_findings':['new upstream handshake passes actual UDP peer as source after first packet',
          'upstream serverPacketConn updates remote peer on every packet; old patch additionally locked first peer/IP and closed/released failure resources'],
        'source':['https://github.com/SagerNet/sing/blob/'+sing_commit+'/protocol/socks/handshake.go#L251',
                  'https://github.com/SagerNet/sing/blob/'+sing_commit+'/common/bufio/bind.go#L132'],
        'required_cases':['IPv4/IPv6 UDP physical source differs from TCP control port','foreign peer IP/port cannot hijack association',
                          'first invalid packet/response error closes and releases','TCP close/UDP timeout/restart never leaks resources'],
        'decision':'do not blindly reapply old patch; re-run historical source-rule fixtures and prove desired peer-lock semantics on candidate'},
      'process':{'old_patch':'Vendor/patches/sing-box-v1.14.0-libproc-owner.patch',
        'source_findings':['candidate uses upstream darwin snapshot/PID finder and 200ms cache; no local libproc fallback symbols are present',
                          'old ProcessLookupDestination/Network fields are absent; router uses metadata.Network/Source/OriginDestination',
                          'shared/wildcard UDP matching and stale PID/source tuple races require regression evidence'],
        'source':[source('common/process/searcher_darwin_shared.go',77,commit),source('route/process_cache.go',39,commit)],
        'required_cases':['mixed SOCKS/HTTP/UDP physical client tuple and upstream destination divergence','same-EUID nonroot IPv4/IPv6 TCP/UDP attribution',
                          'negative process_name/process_path must not attribute App or unrelated PID','shared/inherited sockets and wildcard ambiguity fail conservatively',
                          'process exit/PID reuse/cache refresh/burst bounded behavior','CGO/non-CGO and permission errors report unknown without elevating'],
        'decision':'static source difference only; defer patch retain/rewrite/remove decision until S4 candidate regressions'},
      'historical_receipts':['docs/implementation/source-rule-validation.md','docs/implementation/process-owner-fallback.md','docs/implementation/process-rule-validation.md'],
      'R01_R13':'unverified'}
    (CANDIDATE/'patch-regression.json').write_bytes(encode(patches))
    print(json.dumps({'indexes':list(index['C']),'CLI_commands':len(cli),'RPC_methods':len(rpc),'platform_methods':len(methods)},ensure_ascii=False))

if __name__=='__main__':main()
