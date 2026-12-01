# -*- coding: utf-8 -*-
"""Offline, chain-specific metadata checks. Never parse/compile/run Go or Swift."""
import ast,copy,re
from common import *

GOMOBILE='b2c30f47825831593d6980af8191527490f9c968'
TREE='1bad9ee90a904d4502df71fd19cc59e409814939'
VENDOR=ROOT/'Vendor/candidates/sing-box-1.14.2'
EXPECTED={
 'module-pin':(43,43,['github.com/sagernet/gomobile v0.1.12']),
 'getter-interface':(18,24,['type TunOptions interface','GetDNSMode() *StringBox']),
 'getter-implementation':(98,100,['func (o *tunOptions) GetDNSMode() *StringBox','return wrapString(o.Options.DNSMode)']),
 'getter-options':(82,88,['type tunOptions struct','*tun.Options']),
 'dns-string-field':(69,81,['type Options struct','DNSMode                               string']),
 'apple-consumer':(28,58,['guard let options else','if options.getAutoRoute()','if options.getDNSMode()!.value != LibboxDNSModeDisabled','try options.getDNSServerAddress()']),
 'apple-build-entry':(26,43,['"target", "android"','build_shared.FindMobile()','case "apple":','buildApple()']),
 'apple-build-tags':(56,78,['sharedTags = append','darwinTags = append','debugTags = append']),
 'apple-build-selection':(191,229,['if platform != ""','else if debugEnabled','bindTarget = "ios"','ios,iossimulator,tvos,tvossimulator,macos','-tags-not-macos=with_low_memory','append(sharedTags, darwinTags...)']),
 'apple-build-invocation':(229,235,['"./experimental/libbox"','exec.Command(build_shared.GoBinPath+"/gomobile"','err := command.Run()']),
 'find-mobile':(92,106,['func FindMobile()','filepath.Join(build.Default.GOPATH, "bin")','"gobind.exe"','"gobind"','GoBinPath = goBin']),
 'path-gobind':(100,108,['if !buildN','exec.LookPath("gobind")','gobind = "gobind"']),
 'target-package-load':(114,137,['packages.Load(packagesConfig(targets[0]), args...)','case isApplePlatform','if !xcodeAvailable()','goAppleBind(gobind']),
 'package-environment':(218,228,['func packagesConfig','"GOARCH="+t.arch','"GOOS="+platformOS(t.platform)','"CGO_ENABLED=1"','platformTags(t.platform)','config.BuildFlags']),
 'gobind-load-mode':(59,74,['packages.NeedTypes | packages.NeedSyntax | packages.NeedTypesInfo','BuildFlags','allPkg, err := packages.Load']),
 'reverse-binding-branch':(75,145,['"Java/"','"ObjC/"','if len(classes) > 0 || len(otypes) > 0','genJavaPackages','genObjcPackages','allPkg, err = packages.Load']),
 'type-handoff':(147,160,['// Ignore pkg.Errors.','typePkgs[i] = pkg.Types','astPkgs[i] = pkg.Syntax','genPkg(l, pkg, astPkgs[i]']),
 'generator-config':(28,48,['func genPkg','Pkg:    p','Pkg:     conf.Pkg','Files:   astFiles']),
 'go-emitter-selection':(117,121,['case "go":','processErr(bind.GenGo(conf))']),
 'objc-emitter-selection':(136,149,['case "objc":','bind.ObjcGen','g.Init(otypes)','g.GenGoH()','g.GenH()']),
 'go-stub-emitter':(36,59,['func GenGo(conf *GeneratorConfig) error','Pkg:     conf.Pkg','g.Init()','g.gen()','format.Source(src)']),
 'exported-type-selection':(127,170,['scope := g.Pkg.Scope()','scope.Names()','!obj.Exported()','obj.Type().(*types.Named)','named.Underlying()','case *types.Struct:','case *types.Interface:']),
 'supported-type-selection':(486,523,['func (g *Generator) isSupported','types.String, types.UntypedString','case *types.Pointer:','case *types.Named:','g.validPkg(t.Obj().Pkg())']),
 'struct-proxy-emission':(202,220,['func (g *goGen) genStruct','exportedFields(T)','exportedMethodSet(types.NewPointer(obj.Type()))','!g.isSupported(t)','skipped field']),
 'implicit-import':(1,9,['//go:build mobile_implicit','_ "github.com/sagernet/gomobile/bind/seq"']),
}

def check_lock(v):
 tag=read(OUT/'metadata/gomobile-tag-ref.json')
 commit=read(OUT/'metadata/gomobile-commit.json')
 tree=read(OUT/'metadata/gomobile-canonical-tree.json')
 assert v['repository']=='SagerNet/gomobile' and v['tag']=='v0.1.12'
 assert tag['ref']=='refs/tags/v0.1.12' and tag['object']['type']=='commit'
 assert tag['object']['sha']==commit['sha']==v['commit']==GOMOBILE
 assert commit['tree']['sha']==tree['sha']==v['canonical_tree']==TREE
 assert TREE!=GOMOBILE and tree['truncated'] is False and v['tree_not_truncated'] is True
 assert v['tag_resolution']==[{'sha':GOMOBILE,'type':'commit'}]
 assert v['core_commit']==BOX and v['runtime_executed']==0
 assert v['installed_tool_binary_version']=='unverified; source module tag is not local executable proof'

def source_index():
 return {
  'SagerNet/gomobile':(GOMOBILE,read(OUT/'metadata/gomobile-canonical-tree.json')),
  'SagerNet/sing-box':(BOX,read(VENDOR/'metadata/tree.json')),
  'SagerNet/sing-tun':('ddaa4ca25e3bcb776d6ce81f4477b3becb5426de',read(VENDOR/'refinements/s0-a3/metadata/tun/tree.json')),
  'SagerNet/sing-box-for-apple':('9f828a26c8ef437ffc0660693acf794a1649bd5e',read(VENDOR/'refinements/s0-backend-1/metadata/core-pinned-apple-tree.json')),
 }
INDEX=source_index()
INHERITED=read(ROOT/'docs/evidence/v3-s0-backend-1/source-refs.json')['refs']

def check_ref(v):
 start,end,needles=EXPECTED[v['id']]
 assert (v['line_start'],v['line_end'])==(start,end),'semantic source context is incomplete or mismatched'
 commit,tree=INDEX[v['repository']]
 assert v['commit']==commit and not tree['truncated']
 entry=next(r for r in tree['tree'] if r['path']==v['path'])
 p=ROOT/v['local_path'];b=p.read_bytes()
 assert entry['type']=='blob' and entry['size']==len(b)==v['bytes']
 assert entry['sha']==blob(b)==v['git_blob_sha1'] and sha(b)==v['sha256']
 assert v['excerpt']=='\n'.join(b.decode().splitlines()[start-1:end])
 assert all(n in v['excerpt'] for n in needles),(v['id'],'wrong semantic anchor')
 assert v['url']==f"https://github.com/{v['repository']}/blob/{commit}/{v['path']}#L{start}"
 if v['inherited_source_ref']:
  previous=INHERITED[v['inherited_source_ref']]
  assert all(v[k]==previous[k] for k in ['repository','commit','path','local_path','bytes','sha256','git_blob_sha1'])
 else:
  assert v['id']=='module-pin' or p.is_relative_to(OUT/'source')

def check_contract(v):
 assert v['target']=='libbox.StringBox / wrapString' and v['runtime_executed']==0
 assert v['private_key_or_user_configuration_access']==v['files_deleted']==0
 check_lock(v['fixed_generator'])
 u=v['original_contract']
 assert u['status']=='unverified'
 expected={'declaration','members','receiver_methods','wrapString_signature','wrapString_body','nil_semantics','empty_string_semantics','exact_producer_template_or_transform','selection_conditions_for_this_type'}
 assert set(u)==expected|{'status'} and all(u[k] is None for k in expected),'unproven original type contract'
 assert v['known_getter_contract']['declared_output']=='*StringBox'
 assert v['known_getter_contract']['call_argument_declared_type']=='string'
 assert v['known_getter_contract']['call_argument_expression']=='o.Options.DNSMode'
 apple=v['Apple_use']
 assert apple['condition_line']==47 and apple['condition']=='options.getDNSMode()!.value != LibboxDNSModeDisabled'
 assert apple['original_Go_member_mapping']=='unverified; .value use is not member declaration'
 assert apple['runtime_nil_result']=='unverified; forced unwrap alone is no observed crash or nonnil guarantee'
 tool=v['tool_selection']
 assert tool['same_gobind_identity']=='unverified; source does not establish PATH target equals GOPATH/bin checked file'
 assert tool['installed_gomobile_version']==tool['installed_gobind_version']=='unverified'
 assert v['generic_generator_conditions']['pkg_errors_boundary']=='ignored by inspected type handoff; no inference of successful type checking, generated ABI, or inevitable total build failure'
 assert all(x=='unverified' for x in v['generated_product_evidence'].values())
 f=v['frozen_acceptance']
 assert f['old_BACKEND1_manifest_sha256']==OLD_MANIFEST
 assert f['B1_full_direct_type_closure']=='unverified'
 assert f['native_libbox_handler_getter_counts']==[34,27,7,20] and f['A4_partial_count']==7
 assert f['R01_R13']==f['U_M']=='unchanged' and f['new_platform_statuses']==0
 assert f['total_record_owner']=='T0; this package does not update main records'

def check_scope_path(relative,kind='regular'):
 p=ROOT/relative
 assert kind=='regular' and not p.is_symlink() and not any(x.is_symlink() for x in p.parents if x!=ROOT)
 assert '..' not in Path(relative).parts and not Path(relative).is_absolute()
 assert any(p.is_relative_to(ROOT/s) for s in SCOPES)
 assert p.suffix in {'.py','.json','.go','.md','.log'}
 if p.suffix=='.go':
  assert relative in {r['local_path'] for r in read(EVIDENCE/'acquisition.json') if r['git_blob_sha1']}

def run():
 assert not (EVIDENCE/'manifest.json').exists(),'sealed package: do not overwrite validation receipt'
 checks=[]
 def passed(name,detail):checks.append({'name':name,'status':'passed','detail':detail})
 lock=read(EVIDENCE/'generator-lock.json');check_lock(lock)
 passed('tag-commit-canonical-tree','lightweight tag→actual commit→actual canonical tree; no commit alias substitution')
 acquisitions=read(EVIDENCE/'acquisition.json')
 assert len(acquisitions)==11
 for r in acquisitions:
  assert pin(ROOT/r['local_path'])=={k:r[k] for k in ['path','bytes','sha256'] if k in r}|{'path':r['local_path']}
  assert r['status']==200 and r['execution']=='none; source is data'
  if r['git_blob_sha1']:assert blob((ROOT/r['local_path']).read_bytes())==r['git_blob_sha1']==r['expected_blob']
 assert len([r for r in acquisitions if r['git_blob_sha1']])==8
 passed('acquisition-readback','11 individual receipts; 3 public metadata and 8 selected production sources; SHA256 and Git blob')
 source=read(EVIDENCE/'source-refs.json');refs=source['refs']
 assert source['ref_count']==len(refs)==25 and set(refs)==set(EXPECTED)
 for r in refs.values():check_ref(r)
 # Exact single-line disambiguation; the next line is a different operation.
 apple=(ROOT/refs['apple-consumer']['local_path']).read_text().splitlines()
 assert 'getDNSMode()!.value' in apple[46] and 'getDNSServerAddress()' in apple[47]
 passed('source-chain-and-semantic-context','25 refs match fixed commit/path/blob/hash/lines; tools, conditional loading, pkg.Errors, existing exported types, getter and actual Swift47')
 contract=read(EVIDENCE/'type-addendum.json');check_contract(contract)
 lookup=read(EVIDENCE/'lookup-results.json')
 assert lookup['declaration_found'] is False and lookup['exact_producer_transform_found'] is False
 assert len(lookup['checked_saved_production_files'])==16
 for r in lookup['checked_saved_production_files']:
  assert pin(ROOT/r['path'])=={k:r[k] for k in ['path','bytes','sha256']}
  assert blob((ROOT/r['path']).read_bytes())==r['git_blob_sha1'] and not r['declaration_candidates']
 passed('type-gap-and-layer-boundary','unknown members/methods/helper/nil-empty retain null; no produced binding/ABI/typecheck/build/runtime claim or local-tool identity inference')
 negatives=[]
 def rejected(name,fn,byte_valid=False):
  try:fn()
  except (AssertionError,KeyError,StopIteration,ValueError):
   negatives.append({'name':name,'result':'rejected','fixture':'in-memory metadata only','byte_valid_wrong_semantic_anchor':byte_valid})
  else:raise AssertionError('negative unexpectedly accepted: '+name)
 def badlock(name,key,value):
  m=copy.deepcopy(lock);m[key]=value;rejected(name,lambda:check_lock(m))
 badlock('wrong-module-tag','tag','v0.1.11')
 badlock('HEAD-as-fixed-commit','commit','HEAD')
 badlock('commit-alias-as-canonical-tree','canonical_tree',GOMOBILE)
 badlock('truncated-tree-assumed-complete','tree_not_truncated',False)
 for name,id,a,b in [
  ('getter-call-without-declared-output','getter-implementation',99,100),
  ('Swift-next-line48-as-DNSMode-condition','apple-consumer',48,48),
  ('GoBinPath-alone-as-tool-validation','find-mobile',92,93),
  ('LookPath-cropped-before-executable-selection','path-gobind',100,101),
  ('NeedTypes-as-completed-error-free-check','type-handoff',147,149),
  ('named-struct-crop-without-exported-selection','exported-type-selection',148,155),
  ('basic-string-support-as-exact-producer','supported-type-selection',502,503),
 ]:
  m=copy.deepcopy(refs[id]);m['line_start']=a;m['line_end']=b
  m['excerpt']='\n'.join((ROOT/m['local_path']).read_text().splitlines()[a-1:b])
  m['url']=m['url'].split('#')[0]+f'#L{a}'
  rejected(name,lambda m=m:check_ref(m),True)
 m=copy.deepcopy(refs['find-mobile']);m['path']='cmd/internal/build_libbox/main.go'
 rejected('right-bytes-wrong-production-path',lambda:check_ref(m))
 m=copy.deepcopy(refs['path-gobind']);m['git_blob_sha1']='0'*40
 rejected('wrong-git-blob',lambda:check_ref(m))
 def badcontract(name,section,key,value):
  m=copy.deepcopy(contract);m[section][key]=value;rejected(name,lambda:check_contract(m))
 for name,key,value in [
  ('Swift-value-inferred-as-Go-members','members',[{'name':'Value','type':'string'}]),
  ('unseen-receiver-method-set','receiver_methods',[]),
  ('call-inferred-as-original-wrapString-signature','wrapString_signature','func wrapString(string) *StringBox'),
  ('forced-unwrap-inferred-as-nonnil-guarantee','nil_semantics','never nil'),
  ('native-default-inferred-as-wrap-empty-behavior','empty_string_semantics','hijack'),
  ('generic-generator-inferred-as-exact-producer','exact_producer_template_or_transform','bind/gen.go'),
 ]:badcontract(name,'original_contract',key,value)
 badcontract('PATH-GOPATH-assumed-same-tool','tool_selection','same_gobind_identity','verified')
 badcontract('go-mod-pin-as-installed-version','tool_selection','installed_gomobile_version','v0.1.12')
 badcontract('ignored-pkg-Errors-as-build-success','generated_product_evidence','type_check_or_build','passed')
 badcontract('source-as-actual-binding-ABI','generated_product_evidence','ABI','verified')
 badcontract('old-denominator-rewritten','frozen_acceptance','native_libbox_handler_getter_counts',[34,28,7,20])
 badcontract('B1-closure-promoted-without-direct-type','frozen_acceptance','B1_full_direct_type_closure','verified')
 rejected('outside-four-scopes',lambda:check_scope_path('Sources/Forbidden.go'))
 rejected('symlink-output-entry',lambda:check_scope_path(str((EVIDENCE/'README.md').relative_to(ROOT)),kind='symlink'))
 rejected('unselected-test-source',lambda:check_scope_path(str((OUT/'source/gomobile/bind/gen_test.go').relative_to(ROOT))))
 save(EVIDENCE/'negative-cases.json',{'format':'s0-backend-type-1-negative-v1','cases':negatives,'count':len(negatives),'byte_valid_wrong_semantic_anchor_count':sum(r['byte_valid_wrong_semantic_anchor'] for r in negatives),'runtime_executed':0})
 passed('chain-specific-negative-cases',f"{len(negatives)} in-memory rejection cases; {sum(r['byte_valid_wrong_semantic_anchor'] for r in negatives)} byte-valid wrong semantic crops")
 baseline=read(EVIDENCE/'baseline.json')
 for r in baseline['direct_inputs']:assert pin(ROOT/r['path'])==r
 audit=frozen();assert audit==baseline['frozen_audit']
 oldbase=read(ROOT/'docs/evidence/v3-s0-backend-1/baseline.json')
 expected={r['path'] for r in oldbase['protected_files'] if r['path'].startswith(('Sources/','Tests/'))}
 actual={str(p.relative_to(ROOT)) for parent in ['Sources','Tests'] for p in (ROOT/parent).rglob('*') if p.is_file()}
 assert expected==actual,'protected product/test additions or deletions'
 save(EVIDENCE/'frozen-scope-audit.json',{'as_of_UTC':stamp(),'status':'passed','covered_frozen_union':audit,'protected_Source_Test_membership':'exact existing set; no additions/deletions','writes':'only four initially absent scopes','scope_limit':'hash audit covers declared inherited frozen union and separately pinned manifest, not a global filesystem watch','old_B1':'unverified; frozen','old_counts_R01_R13_U_M':'unchanged','runtime_executed':0})
 passed('accepted-frozen-and-protected-scope','2769 regular union plus separate manifest; old baseline unchanged; only two pre-declared T0 main records; protected Sources/Tests exact set')
 files=[p for scope in SCOPES for p in (ROOT/scope).rglob('*') if p.is_file() or p.is_symlink()]
 for p in files:
  check_scope_path(str(p.relative_to(ROOT)))
  if p.suffix=='.json':read(p)
  if p.suffix=='.py':
   tree=ast.parse(p.read_text(),filename=str(p))
   assert not any(isinstance(n,ast.Import) and any(a.name in {'subprocess','ctypes'} for a in n.names) for n in ast.walk(tree))
   assert not any(isinstance(n,ast.Call) and isinstance(n.func,ast.Name) and n.func.id in {'exec','eval'} for n in ast.walk(tree))
 doc=(EVIDENCE/'README.md').read_text();assert doc.count('```')%2==0
 for link in re.findall(r'\]\(([^)]+)\)',doc):
  if not link.startswith('https://') and link not in {'validation.json','manifest.json'}:assert (EVIDENCE/link).is_file()
 assert '**B1 完整直接型別閉合仍為「未驗證」**' in doc and '**47 行**' in doc
 passed('owned-artifact-readback','all owned files confined, no symlinks; JSON readback and Python AST only; Markdown links/fences/source status checked')
 result={'format':'s0-backend-type-1-validation-v1','as_of_UTC':stamp(),'status':'passed','metadata_checks':checks,'metadata_check_count':len(checks),'negative_case_count':len(negatives),'byte_valid_wrong_semantic_anchor_count':sum(r['byte_valid_wrong_semantic_anchor'] for r in negatives),
  'source_ref_count':25,'saved_production_lookup_count':16,'acquisition_receipt_count':11,'runtime_executed':0,
  'necessary_type_closure':'unverified; metadata package validation does not satisfy missing T1/T2 direct type evidence',
  'requirements':{'T1':'unverified','T2':'unverified: source getter/use relation recorded; original contract missing','T3':'passed','T4':'passed for source-only metadata scope'},
  'old_manifest_untouched':OLD_MANIFEST,'no_old_validation_replay':True,'frozen_audit_sha256':sha((EVIDENCE/'frozen-scope-audit.json').read_bytes()),'negative_cases_sha256':sha((EVIDENCE/'negative-cases.json').read_bytes())}
 save(EVIDENCE/'validation.json',result)
 print(f"metadata checks {len(checks)} passed; {len(negatives)} negatives rejected ({result['byte_valid_wrong_semantic_anchor_count']} byte-valid wrong contexts); B1/T1/T2 direct type remains unverified; product/runtime executions 0")

if __name__=='__main__':run()
