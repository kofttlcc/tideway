# -*- coding: utf-8 -*-
"""Validate source-only evidence and in-memory corruption fixtures.

No product module, Go/Swift source, constructor, FD, helper, database or OS
configuration is executed. Only bounded public/source metadata is read.
"""
import ast,copy,hashlib,json,os,re
from pathlib import Path
from urllib.parse import urlparse
from common import ROOT,CODE,OUT,EVIDENCE,BUILD,SCOPES,BOX,S2C2_MANIFEST,T0_POST_ACCEPTED,read,save,pin,sha,blob,stamp
from semantic_rules import RULES,verify_semantics

CLIENT='9f828a26c8ef437ffc0660693acf794a1649bd5e'
SING='87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
TUN='ddaa4ca25e3bcb776d6ce81f4477b3becb5426de'
MARKETING='742a6d5e25c9f4f8b91773f0f7e516c1c850e46b'
TREE='9c83047dcdfeae0cb60fa23b2d9e5cb89685f465'
HOSTS={'raw.githubusercontent.com','api.github.com','developer.apple.com','sing-box.sagernet.org'}
checks=[];negatives=[]
def check(name,fn):
 detail=fn();checks.append({'id':name,'status':'passed','detail':detail})

def expect_reject(name,fn,category):
 try:fn()
 except (AssertionError,ValueError,KeyError,IndexError) as e:
  negatives.append({'id':name,'status':'rejected-as-required','category':category,'reason':str(e),'fixture':'in-memory metadata only; no resource/core/OS execution'})
 else:raise AssertionError(('corrupt fixture was accepted',name))

def exact_record(row):
 assert pin(ROOT/row['path'])==row,('frozen receipt drift',row['path'])

def allowed_path(path):
 p=Path(path)
 assert not p.is_absolute() and '..' not in p.parts,('path escape',path)
 assert any(path.startswith(s+'/') for s in SCOPES),('outside four new scopes',path)
 assert not (ROOT/p).is_symlink(),('new-scope symlink',path)

def no_link(row):
 assert row['kind']=='file',('new package regular files only',row.get('path'))

base=read(EVIDENCE/'baseline.json');refs=read(EVIDENCE/'source-refs.json')['refs']
catalog=read(EVIDENCE/'callback-catalog.json');payloads=read(EVIDENCE/'payload-contracts.json')
claims=read(EVIDENCE/'claims.json')['claims'];claimmap={x['id']:x for x in claims}
contract=read(EVIDENCE/'internal-contract.json');future=read(EVIDENCE/'future-verification.json')
acq=read(EVIDENCE/'acquisition.json');correlation=read(EVIDENCE/'core-source-correlation.json')

def validate_ref(r):
 p=ROOT/r['local_path'];assert p.is_file() and not p.is_symlink()
 data=p.read_bytes();assert len(data)==r['bytes'] and sha(data)==r['sha256']
 lines=data.decode('utf-8').splitlines();s,e=r['line_start'],r['line_end']
 assert 1<=s<=e<=len(lines)
 assert '\n'.join(lines[s-1:e])==r['excerpt'],('excerpt mismatch',r['id'])
 if r['kind']=='production-source' or r['repository']:
  assert blob(data)==r['git_blob_sha1']
  assert r['commit'] in {BOX,SING,TUN,CLIENT,MARKETING},('unfixed source',r['id'])
  if '/source/apple-core-client/' in r['local_path']:
   assert r['commit']==CLIENT,('marketing label substituted for core gitlink',r['id'])
  assert r['url'].startswith('https://github.com/'+r['repository']+'/blob/'+r['commit']+'/')
 assert r['direction'] and r['platform'] and r['evidence_level'].startswith('source only; no constructor/check/start/compile')

def validate_claim_bytes(c):
 assert c['id'] in RULES and c['bindings']
 for b in c['bindings']:
  r=refs[b['ref']];lines=(ROOT/r['local_path']).read_text().splitlines()
  s,e=b['line_start'],b['line_end'];assert 1<=s<=e<=len(lines)
  assert b['excerpt']=='\n'.join(lines[s-1:e]),('claim exact readback failed',c['id'],b['ref'])

def declarations(path,name,kind):
 """Independent declaration readback, including embedded members and line IDs."""
 lines=path.read_text().splitlines()
 opening=re.compile(r'^type\s+'+re.escape(name)+r'\s+'+kind+r'\s*\{$')
 starts=[n for n,line in enumerate(lines) if opening.fullmatch(line.strip())]
 assert len(starts)==1,(path,name,starts)
 first=starts[0];depth=1;out=[]
 for n in range(first+1,len(lines)):
  text=lines[n].strip()
  depth+=text.count('{')-text.count('}')
  if depth==0:return out
  if text and not text.startswith('//'):out.append({'declaration':text,'line':n+1})
 raise AssertionError(('unterminated declaration',path,name))

def validate_callbacks(c):
 definitions=[('native','FIXED.native-platform','PlatformInterface',34),('libbox','FIXED.stock-platform','PlatformInterface',27),('CommandServerHandler','FIXED.command-handler','CommandServerHandler',7),('TunOptions','FIXED.tun-getters','TunOptions',20)]
 for group,key,type_name,count in definitions:
  expected=declarations(ROOT/refs[key]['local_path'],type_name,'interface')
  rows=c[group];assert len(expected)==len(rows)==count
  assert [r['signature'] for r in rows]==[r['declaration'] for r in expected]
  assert [r['line'] for r in rows]==[r['line'] for r in expected]
  assert len({r['method'] for r in rows})==count
 for row in c['native']:
  assert all(row.get(k) for k in ['direction','stock_behavior','official_Apple_consumer','existing_App','official_executable','thin_adapter','PID_FD_context_Close'])
  assert row['source_ref'] in refs and row['Apple_ref'] in refs
  assert row['runtime']=='unverified'
 assert next(r for r in c['native'] if r['method']=='MyInterfaceAddress')['stock_mapping']==[]
 register=next(r for r in c['libbox'] if r['method']=='RegisterMyInterface')
 assert register['native_mapping']==['OpenInterface'] and 'associated' in register['mapping_kind']
 assert c['native_count']==34 and c['libbox_count']==27 and c['handler_count']==7 and c['tun_getter_count']==20
 return {'native':34,'libbox':27,'handlers':7,'getters':20,'methods':88,'native_selectors':sum(r['method'].startswith('UsePlatform') for r in c['native'])}

def validate_payloads(value):
 rows=value['payloads'];names={r['name'] for r in rows};assert len(names)==len(rows)
 count=0;operation_count=0
 for r in rows:
  type_name=r['declaration_type']
  expected=declarations(ROOT/refs[r['source_ref']]['local_path'],type_name,r['kind'])
  assert r['members']==expected,('payload members/lines incomplete',r['name'])
  count+=len(expected)
  operations=[]
  for n,line in enumerate((ROOT/refs[r['source_ref']]['local_path']).read_text().splitlines()):
   if line.startswith('func ('):
    receiver,tail=line.split(') ',1) if ') ' in line else ('','')
    if receiver.split() and receiver.split()[-1].lstrip('*')==type_name:
     method=tail.split('(',1)[0];signature=line[:-2] if line.endswith(' {') else line
     operations.append({'method':method,'signature':signature,'line':n+1})
  assert r['operations']==operations,('direct payload receiver-method omission',r['name'])
  operation_count+=len(operations)
 native=next(r for r in rows if r['name']=='native.tun.Options')
 assert len(native['members'])==value['native_Options_field_count']==46
 required={'native.NetworkManager','native.Lifecycle','native.NetworkInterface','native.WIFIState','native.control.Interface','native.control.InterfaceFinder','native.Notification','native.SystemProxyStatus','libbox.Notification','libbox.SystemProxyStatus','libbox.ExchangeContext','native.BridgeSession','libbox.BridgeSession','native.ShellSession','libbox.ShellSession'}
 assert required<=names
 direct={'libbox.StringBox','libbox.StringIterator','libbox.Int32Iterator','libbox.NetworkInterfaceIterator','libbox.NeighborEntryIterator','libbox.NeighborEntry','libbox.RoutePrefix','libbox.RoutePrefixIterator','libbox.Func'}
 unresolved={r['name'] for r in value['unresolved_direct_types']}
 assert not names & unresolved and direct<=names|unresolved
 assert unresolved in [set(),{'libbox.StringBox'}],('required direct type silently omitted',direct-names-unresolved)
 if unresolved:
  assert value['direct_type_closure'].startswith('unverified') and all('unverified' in r['declaration'] for r in value['unresolved_direct_types'])
 else:assert value['direct_type_closure'].startswith('complete fixed-source declarations')
 assert len(rows)==46+(not unresolved) and count>=242 and operation_count>=25
 return {'declared_types':len(rows),'original_members_including_embedded':count,'receiver_operations':operation_count,'unique_source_files':len({refs[r['source_ref']]['local_path'] for r in rows}),'native_Options':46,'required_direct_wrappers':9,'unresolved_direct_types':sorted(unresolved),'full_direct_type_closure':'unverified' if unresolved else 'fixed declarations complete; generated ABI/runtime unverified'}

def validate_acquisition(rows):
 assert len({(r['url'],r['local_path']) for r in rows})==len(rows)
 for r in rows:
  allowed_path(r['local_path']);u=urlparse(r['url']);assert u.scheme=='https' and u.hostname in HOSTS
  assert not any(x in u.path.lower() for x in ['/archive/','.zip','.tar','/assets/','/testdata/','/fixtures/','/certificates/','/privatekeys/'])
  p=ROOT/r['local_path'];data=p.read_bytes();assert len(data)==r['bytes'] and sha(data)==r['sha256'] and len(data)<=2_000_000
  data.decode('utf-8');assert r['status']==200 and r['acquired_UTC'] and r['execution'].startswith('none')
  if r['expected_git_blob']:assert blob(data)==r['expected_git_blob']
  if r['kind']=='production-source':assert len(u.path.split('/')[3])==40
 return {'receipts':len(rows),'successful_URLs':len({r['url'] for r in rows}),'production_files':sum(r['kind']=='production-source' for r in rows),'official_documents':sum(r['kind']=='official-document' for r in rows)}

def validate_lineage(v):
 assert v['core_commit']==BOX and v['client_gitlink_commit']==CLIENT and v['client_tree']==TREE
 rows=v['selected_source_blob_correlations'];assert len(rows)==20
 tree=read(OUT/'metadata/core-pinned-apple-tree-by-tree-id.json')
 assert tree['sha']==TREE and not tree['truncated']
 index={r['path']:r for r in tree['tree']}
 # Marketing has17 local counterparts. Three additional comparison pins are
 # retained metadata observations, not three extra local byte readbacks.
 def literal(path,name):
  for node in ast.parse(path.read_text()).body:
   if isinstance(node,ast.Assign) and any(isinstance(t,ast.Name) and t.id==name for t in node.targets):return ast.literal_eval(node.value)
  raise AssertionError((path,name))
 marketing_pins=read(EVIDENCE/'apple-version-lock.json')['files_blob_pins'] | literal(CODE/'acquire_selected.py','FILES')['apple-client'] | literal(CODE/'acquire_lineage.py','MORE')
 link=read(OUT/'metadata/core-apple-gitlink.json');commit=read(OUT/'metadata/core-pinned-apple-commit.json')
 assert link['sha']==CLIENT and link['type']=='submodule' and commit['sha']==CLIENT and commit['tree']['sha']==TREE and commit['parents'][0]['sha']==MARKETING
 formal_bytes=0;paired=0;equal=0
 for r in rows:
  data=(ROOT/r['local_path']).read_bytes();formal_bytes+=len(data)
  assert blob(data)==index[r['path']]['sha']==r['git_blob_sha1']
  assert marketing_pins[r['path']]==r['version_label_git_blob_sha1']
  assert r['same_selected_source_blob']==(r['git_blob_sha1']==r['version_label_git_blob_sha1'])
  assert r['core_gitlink_commit']==CLIENT and r['App_version_label_commit']==MARKETING
  old=OUT/'source/apple-client'/r['path']
  if old.is_file():
   assert blob(old.read_bytes())==r['version_label_git_blob_sha1']
   paired+=1;equal+=old.read_bytes()==data
 assert formal_bytes==317774 and sum(r['same_selected_source_blob'] for r in rows)==19 and paired==17 and equal==16
 assert next(r for r in rows if not r['same_selected_source_blob'])['path']=='sing-box.xcodeproj/project.pbxproj'
 assert 'unverified' in v['framework_and_released_binary_provenance'] and 'not selected/implemented' in v['native_custom_Options_consumer_and_partial5']
 return {'formal_client_files':20,'formal_client_bytes':formal_bytes,'tree_blob_matches_marketing':19,'local_double_byte_comparisons':17,'double_byte_equal':16,'framework_ABI_runtime':'unverified'}

def frozen_scope():
 assert base['own_scopes']==SCOPES and base['S2C2_manifest_sha256']==S2C2_MANIFEST
 assert sha((ROOT/'docs/evidence/v3-s2-catalog-2/manifest.json').read_bytes())==S2C2_MANIFEST
 for group,size in [('inherited_frozen_regular_files',2615),('protected_files',176),('direct_inputs',10)]:
  assert len(base[group])==size
  for row in base[group]:exact_record(row)
 current={str(p.relative_to(ROOT)) for d in ['Sources','Tests','docs/implementation'] for p in (ROOT/d).rglob('*') if p.is_file()}
 current.update(['AGENTS.md','Package.swift','docs/plans/2026-09-10-macos代理App開發計劃.md'])
 assert current=={r['path'] for r in base['protected_files']},'protected file additions/removals'
 for p,expected in T0_POST_ACCEPTED.items():
  assert {k:pin(ROOT/p)[k] for k in ['bytes','sha256']}==expected
  assert any(r['path']==p and r['T0_explicit_post_acceptance_receipt']==pin(ROOT/p) for r in base['explicit_T0_post_acceptance_updates'])
 link_rows=[r for r in read(ROOT/'docs/evidence/v3-s2-catalog-2/manifest.json')['artifacts'] if r['kind']=='symlink']
 assert len(link_rows)==1
 for r in link_rows:
  p=ROOT/r['path'];assert p.is_symlink() and os.readlink(p)==r['target']
 remaining=read(ROOT/'Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/remaining.json')
 assert remaining['remaining_count']==len(remaining['remaining'])==7
 assert not (ROOT/'.git').exists(),'non-Git directory changed'
 return {'frozen_regular_files':2615,'frozen_regular_bytes':sum(r['bytes'] for r in base['inherited_frozen_regular_files']),'protected_regular_files':176,'direct_inputs':10,'historical_inert_link_target_unchanged':1,'T0_main_record_exceptions':2,'A4_partials_unchanged':7,'Git':'absent; no initialization'}

def authored_scope():
 files=[];json_count=python_count=0
 for scope in SCOPES:
  for p in (ROOT/scope).rglob('*'):
   assert not p.is_symlink(),('new symlink',str(p))
   if not p.is_file():continue
   allowed_path(str(p.relative_to(ROOT)));files.append(p)
   if p.suffix=='.json':json.loads(p.read_text());json_count+=1
   if p.suffix=='.py':
    tree=ast.parse(p.read_text());python_count+=1
    assert not any(isinstance(n,(ast.Import,ast.ImportFrom)) and any(a.name.split('.')[0] in {'subprocess','sqlite3','ctypes'} for a in (n.names if isinstance(n,ast.Import) else [ast.alias(name=n.module or '')])) for n in ast.walk(tree))
 report=(EVIDENCE/'README.md').read_text();assert report.count('```')%2==0
 assert f"{len(payloads['payloads'])} 組" in report and '46 個' in report and 'C01–C35' in report and 'F01–F22' in report
 assert report.count('無須籠統再等使用者批准')==1
 for target in re.findall(r'\]\(([^)]+)\)',report):
  if target.startswith(('https://','#')):continue
  # manifest is the sole future output of the seal step; all other report links exist now.
  assert target in {'manifest.json','validation.json'} or (EVIDENCE/target).is_file(),('broken report file link',target)
 for line in report.splitlines():
  if line.startswith('|'):assert line.endswith('|')
 return {'new_regular_files_before_validation_outputs':len(files),'UTF8_JSON_readbacks':json_count,'Python_AST_only':python_count,'Markdown_readback':'links/tables/fences/counters/authorization checked','limit':'audit covers frozen baseline and all four authored scopes; no whole-machine claim'}

def validate_contract(c,f):
 assert len(c['modes'])==4 and len(c['switch_sequence'])==7
 assert c['final_choice'].startswith('T0')
 assert 'one live Box' in c['modes'][1]['recommendation']
 text=json.dumps(c)
 for token in ['sourceRevision/sourceBytesDigest','effectiveRevision/effectiveBytesDigest','generationUUID','coreInstanceUUID','workerPID','FailedDirty','Unknown','deadline','CloseService','no automatic second core','user-control endpoint','APIVersion expected4']:
  assert token in text,('contract missing',token)
 for k in ['native_without_control_service','native_with_user_control_service','private_worker_control']:
  assert c['source_config_rules'][k]
 assert 'visible opt-in' in c['source_config_rules']['native_without_control_service']
 assert 'never replace listener/secret/TLS/services' in c['source_config_rules']['native_with_user_control_service']
 assert 'without blanket renewed human approval' in c['authorization_scope']['future_S4']
 assert f['executed_count']==0 and f['runtime_status']=='unverified' and len(f['cases'])==22
 assert [r['id'] for r in f['cases']]==[f'F{i:02}' for i in range(1,23)]
 for r in f['cases']:
  assert r['required_assertion'] and r['future_trigger'] and r['failure_or_unknown_policy'] and r['permitted_test_resource_scope_to_plan']
  assert r['execution'].startswith('not executed') and set(r['source_refs'])<=set(refs)
 assert 'pipe/socketpair' in f['cases'][6]['permitted_test_resource_scope_to_plan'] and 'pipe/socketpair' in f['cases'][7]['permitted_test_resource_scope_to_plan']
 assert 'FD0' in f['cases'][6]['required_assertion'] and 'FD0' in f['cases'][7]['required_assertion']
 return {'proposed_modes':4,'single_core_switch_phases':7,'future_cases':22,'executed':0,'actual_selection_and_S4_S6_R01_R13':'unverified'}

def claim_anchor_corruption(name,id,key,start,end,original_start=None):
 c=copy.deepcopy(claimmap[id]);b=next(x for x in c['bindings'] if x['ref']==key and (original_start is None or x['line_start']==original_start))
 lines=(ROOT/refs[key]['local_path']).read_text().splitlines()
 b.update(line_start=start,line_end=end,excerpt='\n'.join(lines[start-1:end]))
 validate_claim_bytes(c) # Must pass: reject for semantic mismatch, not stale bytes.
 expect_reject(name,lambda:verify_semantics(c),'byte-valid-but-semantic-wrong-lines')

def run_negatives():
 cases=[
 ('N01-last-native-bridge-omitted','C01','FIXED.native-platform',12,57),
 ('N02-last-EXP-fields-omitted','C01','FIXED.native-options',69,120),
 ('N03-owner-type-header-and-UID-omitted','C03','FIXED.stock-platform',77,92),
 ('N04-NE-proxy-doc-header','C08',DOC_PROXY,1,28),
 ('N05-NE-DNS-doc-header','C08',DOC_DNS,1,32),
 ('N06-public-packetFlow-doc-header','C10',DOC_FLOW,1,27),
 ('N07-WIFI-selector-for-permission','C13','FIXED.stock-wrapper',177,188),
 ('N08-no-start-writer-in-chosen-lines','C22','A3.daemon_options',85,112,124),
 ('N09-unrelated-service-graph-for-cache','C22','A3.cache_graph',247,258),
 ('N10-address-ioctl-for-EEXIST-routes','C20','A3.darwin_routes',234,310),
 ('N11-no-literal-end-for-default-zero','C32','FIXED.bridge-backend',140,146),
 ('N12-FD0-precondition-omitted','C17','A3.darwin_tun',119,128),
 ('N13-PID-distinct-guard-omitted','C30','APP.HelperNetworkSession.identity',5,14),
 ('N14-local-DNS-declarations-only','C35','A3.dns',147,153),
 ('N15-first-monitor-only-for-close','C12',P,288,320,358),
 ('N16-only-auto-route-before-proxy','C06',P,43,58),
 ('N17-only-library-build-before-CI-override','C29',CI,1266,1284,1356),
 ('N18-native-wrapper-bridge-not-shell','C19','FIXED.shell-backend',1,14),
 ('N19-cache-constructor-not-DB-Initialize','C22','A3.cache_start',18,70),
 ('N20-no-cancel-registration','C35','A3.dns',54,59,147),
 ]
 for row in cases:claim_anchor_corruption(*row)
 c=copy.deepcopy(claimmap['C33']);b=c['bindings'][-1];r=refs['APP.CoreAPI'];lines=(ROOT/r['local_path']).read_text().splitlines()
 b.update(ref='APP.CoreAPI',line_start=59,line_end=62,excerpt='\n'.join(lines[58:62]))
 validate_claim_bytes(c);expect_reject('N21-CoreAPI-headers-for-version-readiness',lambda:verify_semantics(c),'byte-valid wrong source role')
 c=copy.deepcopy(claimmap['C30']);c['bindings']=c['bindings'][1:]
 expect_reject('N22-omit-agent-core-identity-proof',lambda:verify_semantics(c),'missing decisive evidence')
 r=copy.deepcopy(refs[P]);r['commit']=MARKETING;r['url']=r['url'].replace(CLIENT,MARKETING)
 expect_reject('N23-byte-equal-marketing-not-core-gitlink',lambda:validate_ref(r),'fixed lineage mismatch')
 r=copy.deepcopy(refs[P]);r['sha256']='0'*64
 expect_reject('N24-source-digest-mismatch',lambda:validate_ref(r),'hash corruption')
 r=copy.deepcopy(refs[P]);r['git_blob_sha1']='0'*40
 expect_reject('N25-source-blob-mismatch',lambda:validate_ref(r),'blob corruption')
 r=copy.deepcopy(refs[P]);r['excerpt']+='\nfalse source'
 expect_reject('N26-source-excerpt-mismatch',lambda:validate_ref(r),'line corruption')
 v=copy.deepcopy(catalog);v['native']=v['native'][:-1]
 expect_reject('N27-getter-subset-native-denominator',lambda:validate_callbacks(v),'callback omission')
 v=copy.deepcopy(catalog);v['native'][0]['signature']=v['native'][0]['signature'].replace('NetworkManager','string')
 expect_reject('N28-original-type-changed',lambda:validate_callbacks(v),'signature mutation')
 v=copy.deepcopy(payloads);next(r for r in v['payloads'] if r['name']=='native.NetworkInterface')['members']=[]
 expect_reject('N29-native-embedded-interface-omitted',lambda:validate_payloads(v),'payload omission')
 v=copy.deepcopy(payloads);next(r for r in v['payloads'] if r['name']=='native.ConnectionOwner')['members'][0]['declaration']='ProcessID int32'
 expect_reject('N30-PID-width-altered',lambda:validate_payloads(v),'payload width corruption')
 v=copy.deepcopy(correlation);v['client_tree']=CLIENT
 expect_reject('N31-commit-as-canonical-tree',lambda:validate_lineage(v),'tree identity mismatch')
 v=copy.deepcopy(correlation);v['selected_source_blob_correlations'][6]['same_selected_source_blob']=True
 expect_reject('N32-different-project-marketing-blob',lambda:validate_lineage(v),'false provenance equality')
 r=copy.deepcopy(base['explicit_T0_post_acceptance_updates'][0]['S2C2_historical_receipt'])
 expect_reject('N33-historical-main-record-hash-rebaseline',lambda:exact_record(r),'unauthorized historical baseline substitution')
 expect_reject('N34-write-outside-assigned-scopes',lambda:allowed_path('Sources/Fake.swift'),'scope escape')
 expect_reject('N35-dotdot-scope-escape',lambda:allowed_path(SCOPES[0]+'/../../Sources/Fake.swift'),'scope escape')
 expect_reject('N36-new-artifact-symlink',lambda:no_link({'kind':'symlink','path':SCOPES[0]+'/link'}),'new-scope link')
 v=copy.deepcopy(future);v['executed_count']=1
 expect_reject('N37-design-marked-runtime-executed',lambda:validate_contract(contract,v),'false runtime status')
 v=copy.deepcopy(contract);v['source_config_rules'].pop('native_with_user_control_service')
 expect_reject('N38-user-control-service-case-omitted',lambda:validate_contract(v,future),'missing control case')
 v=copy.deepcopy(contract);v['source_config_rules']['native_without_control_service']='silently add services'
 expect_reject('N39-silent-native-service-insertion',lambda:validate_contract(v,future),'invisible overlay')
 v=copy.deepcopy(contract);v['authorization_scope']['future_S4']='requires renewed human approval for every local test'
 expect_reject('N40-blanket-S4-reauthorization',lambda:validate_contract(v,future),'authorization scope altered')
 v=copy.deepcopy(payloads);v['payloads']=[r for r in v['payloads'] if r['name']!='libbox.StringIterator']
 expect_reject('N41-direct-iterator-omitted',lambda:validate_payloads(v),'required direct I/O type omission')
 v=copy.deepcopy(payloads);v['unresolved_direct_types']=[];v['payloads']=[r for r in v['payloads'] if r['name']!='libbox.StringBox']
 expect_reject('N42-StringBox-declaration-silently-missing',lambda:validate_payloads(v),'missing direct declaration hidden')
 v=copy.deepcopy(payloads);next(r for r in v['payloads'] if r['name']=='libbox.RoutePrefix')['operations']=[]
 expect_reject('N43-RoutePrefix-getters-omitted',lambda:validate_payloads(v),'direct object method omission')
 v=copy.deepcopy(payloads);next(r for r in v['payloads'] if r['name']=='libbox.Func')['members'][0]['declaration']='Invoke()'
 expect_reject('N44-OnCancel-Invoke-error-erased',lambda:validate_payloads(v),'direct callback output changed')
 return {'in_memory_negative_cases':len(negatives),'byte_valid_semantic_wrong_anchors':21,'executed_resource_tests':0}

P='NEW.source/apple-core-client/Library/Network/ExtensionPlatformInterface.swift'
CI='NEW.source/sing-box/.github/workflows/build.yml'
DOC_PROXY='NEW.official-docs/networkextension--neproxysettings--matchdomains.md'
DOC_DNS='NEW.official-docs/networkextension--nednssettings--matchdomains.md'
DOC_FLOW='NEW.official-docs/networkextension--nepackettunnelprovider--packetflow.md'

def main():
 check('V01-frozen-and-protected-receipts',frozen_scope)
 check('V02-acquisition-readback',lambda:validate_acquisition(acq))
 def source_checks():
  for r in refs.values():validate_ref(r)
  old=read(ROOT/'docs/evidence/v3-s0-a3/backend-review.json')
  assert len(old['refs'])==42
  for alias,n in old['refs'].items():
   prior=old['source'][n];r=refs['A3.'+alias]
   assert all(r[k]==prior[k] for k in ['local_path','line_start','line_end','excerpt','sha256','git_blob_sha1'])
  return {'source_refs':len(refs),'original_A3_anchors_reused_exact':42}
 check('V03-source-SHA-blob-lines-and-roles',source_checks)
 check('V04-complete-original-callbacks',lambda:validate_callbacks(catalog))
 check('V05-direct-payload-member-readback',lambda:validate_payloads(payloads))
 check('V06-official-concrete-Apple-lineage',lambda:validate_lineage(correlation))
 def semantics():
  assert [c['id'] for c in claims]==[f'C{i:02}' for i in range(1,36)] and set(RULES)==set(claimmap)
  decisive=0
  for c in claims:validate_claim_bytes(c);decisive+=verify_semantics(c)
  return {'claims':35,'narrow_bindings':sum(len(c['bindings']) for c in claims),'decisive_ref_groups':decisive,'method':'manual source review plus exact selected-fragment/absence assertions; not a general semantic theorem or runtime proof'}
 check('V07-claim-specific-semantic-anchor-review',semantics)
 check('V08-private-control-single-core-and-future-scope',lambda:validate_contract(contract,future))
 check('V09-semantic-lineage-scope-corruption-negative-cases',run_negatives)
 save(EVIDENCE/'negative-cases.json',{'format':'s0-backend-1-metadata-negative-cases-v1','cases':negatives,'not_product_tests':'in-memory metadata corruption only; no FD, core, GUI, database or macOS execution'})
 save(EVIDENCE/'semantic-anchor-review.json',{'format':'s0-backend-1-semantic-anchor-review-v1','claims':[{'id':c['id'],'statement_sha256':sha(c['statement'].encode()),'semantic_rules':[{'ref':r[0],'required_fragments':r[1],'absent_fragments':r[2] if len(r)>2 else []} for r in RULES[c['id']]],'status':'passed for retained source claim and explicit conditions; runtime unverified'} for c in claims],'scope':'source-specific narrow claims reviewed; original source excerpt bytes never normalized or changed'})
 check('V10-authored-scope-JSON-Python-Markdown',authored_scope)
 requirements=[{'id':f'B{i}','source_design_delivery':'passed-with-documented-source-gap' if i==1 and payloads['unresolved_direct_types'] else 'passed','runtime_and_full_selection_prerequisite':'unverified','basis':f'fixed acceptance-contract B{i}; V01–V10 and source-specific artifacts; B6 seal finalized by seal.py readback'} for i in range(1,7)]
 requirements[0]['full_direct_IO_declaration_closure']=payloads['direct_type_closure']
 report={'format':'s0-backend-1-validation-v1','as_of_UTC':stamp(),'task':'source comparison and private design only','checks':checks,'check_count':len(checks),'failed_checks':0,'negative_cases':len(negatives),'source_design_requirements':requirements,'runtime_executed':0,'full_native_custom_consumer_framework_ABI_build':'unverified','A4_partials':7,'S4_S6_R01_R13_full_App':'unchanged / unverified','manifest':'seal.py creates exact four-scope regular inventory, excludes only manifest itself, validates readback without later writes','evidence_limit':'metadata helper execution proves this evidence package, never product/core/macOS behavior'}
 save(EVIDENCE/'validation.json',report)
 print(json.dumps({'checks_passed':len(checks),'negative_cases_rejected':len(negatives),'refs':len(refs),'payloads':len(payloads['payloads']),'members':sum(len(r['members']) for r in payloads['payloads']),'receiver_operations':sum(len(r['operations']) for r in payloads['payloads']),'unresolved_direct_types':[r['name'] for r in payloads['unresolved_direct_types']],'runtime_executed':0}))

if __name__=='__main__':main()
