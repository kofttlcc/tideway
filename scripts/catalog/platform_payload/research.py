# -*- coding: utf-8 -*-
"""Build one source addendum, with unknown type semantics kept explicit."""
import re
from common import *

GOMOBILE='b2c30f47825831593d6980af8191527490f9c968'
TREE='1bad9ee90a904d4502df71fd19cc59e409814939'
VENDOR=ROOT/'Vendor/candidates/sing-box-1.14.2'
OLD=ROOT/'docs/evidence/v3-s0-backend-1'
oldrefs=read(OLD/'source-refs.json')['refs']
acquired=read(EVIDENCE/'acquisition.json')
lock=read(EVIDENCE/'generator-lock.json')
refs={}

def anchor(id,repository,commit,path,local,start,end,meaning,inherited=None):
 b=(ROOT/local).read_bytes();lines=b.decode().splitlines()
 assert 1<=start<=end<=len(lines)
 if inherited:
  previous=oldrefs[inherited]
  assert (repository,commit,path,local,sha(b),blob(b))==tuple(previous[k] for k in ['repository','commit','path','local_path','sha256','git_blob_sha1'])
 refs[id]={'id':id,'repository':repository,'commit':commit,'path':path,
  'local_path':local,'bytes':len(b),'sha256':sha(b),'git_blob_sha1':blob(b),
  'line_start':start,'line_end':end,'excerpt':'\n'.join(lines[start-1:end]),
  'url':f'https://github.com/{repository}/blob/{commit}/{path}#L{start}',
  'meaning':meaning,'inherited_source_ref':inherited,'evidence_level':'production source text only; no execution'}

def oldanchor(id,key,start,end,meaning):
 r=oldrefs[key]
 anchor(id,r['repository'],r['commit'],r['path'],r['local_path'],start,end,meaning,key)

def newanchor(id,path,start,end,meaning,repo='gomobile'):
 repository='SagerNet/'+repo;commit=GOMOBILE if repo=='gomobile' else BOX
 local=str((OUT/'source'/repo/path).relative_to(ROOT))
 receipt=next(r for r in acquired if r['local_path']==local)
 assert receipt['git_blob_sha1']==blob((ROOT/local).read_bytes())==receipt['expected_blob']
 anchor(id,repository,commit,path,local,start,end,meaning)

anchor('module-pin','SagerNet/sing-box',BOX,'go.mod',str((VENDOR/'upstream/go.mod').relative_to(ROOT)),43,43,'Module requirement; not installed gomobile/gobind version or identity')
oldanchor('getter-interface','FIXED.tun-getters',18,24,'GetDNSMode() *StringBox interface declaration; not StringBox body')
oldanchor('getter-implementation','FIXED.tun-getters',98,100,'Calls wrapString with o.Options.DNSMode; does not declare wrapString')
oldanchor('getter-options','FIXED.tun-getters',82,88,'tunOptions embeds *tun.Options')
oldanchor('dns-string-field','FIXED.native-options',69,81,'Native Options.DNSMode is string; only call argument type is directly known')
oldanchor('apple-consumer','NEW.source/apple-core-client/Library/Network/ExtensionPlatformInterface.swift',28,58,'autoRoute guard; line47 forced unwrap/.value use; not original Go field or generated ABI')
oldanchor('apple-build-entry','NEW.source/sing-box/cmd/internal/build_libbox/main.go',26,43,'Default target android; FindMobile then target==apple dispatch')
oldanchor('apple-build-tags','NEW.source/sing-box/cmd/internal/build_libbox/main.go',56,78,'Fixed shared/darwin/debug tag lists are source data, never executed')
oldanchor('apple-build-selection','NEW.source/sing-box/cmd/internal/build_libbox/main.go',191,229,'Explicit platform overrides; debug ios; otherwise five Apple platforms; conditional flags and tags')
oldanchor('apple-build-invocation','NEW.source/sing-box/cmd/internal/build_libbox/main.go',229,235,'./experimental/libbox and GoBinPath+/gomobile invocation source')
newanchor('find-mobile','cmd/internal/build_shared/sdk.go',92,106,'Only gobind(.exe) file presence under GOPATH/bin, then GoBinPath assignment; no version check','sing-box')
newanchor('path-gobind','cmd/gomobile/bind.go',100,108,'When !buildN use exec.LookPath(gobind), else literal gobind; no equivalence with previously checked GOPATH file')
newanchor('target-package-load','cmd/gomobile/bind.go',114,137,'packages.Load for targets[0]; Apple branch checks Xcode; source conditions only')
newanchor('package-environment','cmd/gomobile/bind.go',218,228,'GOOS/GOARCH/CGO_ENABLED and build/platform tags passed to package loader')
newanchor('gobind-load-mode','cmd/gobind/main.go',59,74,'NeedTypes/NeedSyntax/NeedTypesInfo and tag flags; Load errors handled; not successful type-check evidence')
newanchor('reverse-binding-branch','cmd/gobind/main.go',75,145,'Java/ObjC references may generate reverse-binding packages and reload; no global no-generation claim')
newanchor('type-handoff','cmd/gobind/main.go',147,160,'pkg.Errors ignored in this handoff loop; pkg.Types/Syntax forwarded to genPkg; no overall success/failure inference')
newanchor('generator-config','cmd/gobind/gen.go',28,48,'Loaded package supplied as GeneratorConfig.Pkg and Generator.Pkg')
newanchor('go-emitter-selection','cmd/gobind/gen.go',117,121,'lang go calls bind.GenGo')
newanchor('objc-emitter-selection','cmd/gobind/gen.go',136,149,'lang objc creates ObjcGen and emits headers; actual generated headers not acquired')
newanchor('go-stub-emitter','bind/bind.go',36,59,'GenGo uses supplied package; Init/gen and format.Source; source-only stub generation path')
newanchor('exported-type-selection','bind/gen.go',127,170,'Existing exported package names; named underlying structs/interfaces selected')
newanchor('supported-type-selection','bind/gen.go',486,523,'Basic string supported; pointer-to-named requires validPkg; no exact StringBox transform located')
newanchor('struct-proxy-emission','bind/gengo.go',202,220,'Uses existing exported fields/method set and skips unsupported fields; not a StringBox declaration')
newanchor('implicit-import','bind/implicit.go',1,9,'mobile_implicit blank imports bind/seq only; not StringBox/wrapString declaration')

save(EVIDENCE/'source-refs.json',{'format':'s0-backend-type-1-source-refs-v1','as_of_UTC':stamp(),'refs':refs,'ref_count':len(refs),'fixed_generator':lock,'scope':'one direct type addendum; counts do not replace old BACKEND1 refs or claims','no_execution':True})

# Only retained, relevant production files. This inventory is not a claim of
# complete repository coverage; the exact declaration could be elsewhere.
newfiles=[r for r in acquired if r['git_blob_sha1']]
localpaths=[
 VENDOR/'upstream/experimental/libbox/tun.go',
 VENDOR/'upstream/experimental/libbox/config.go',
 VENDOR/'upstream/experimental/libbox/setup.go',
 VENDOR/'refinements/s0-a3/source/sing-box/experimental/libbox/log.go',
 VENDOR/'refinements/s0-backend-1/source/sing-box/experimental/libbox/iterator.go',
 VENDOR/'refinements/s0-backend-1/source/sing-box/experimental/libbox/http.go',
 VENDOR/'refinements/s0-backend-1/source/sing-box/experimental/libbox/command_client.go',
 VENDOR/'refinements/s0-backend-1/source/sing-box/cmd/internal/build_libbox/main.go',
]
def lookup(p):
 b=p.read_bytes();lines=b.decode().splitlines()
 return {**pin(p),'git_blob_sha1':blob(b),'StringBox_or_wrapString_hits':[{'line':n,'text':line} for n,line in enumerate(lines,1) if re.search(r'\b(?:StringBox|wrapString)\b',line)],
  'declaration_candidates':[{'line':n,'text':line} for n,line in enumerate(lines,1) if re.search(r'^\s*(?:type\s+StringBox\b|func\s+wrapString\b|StringBox\s+(?:struct|interface)\b)',line)],'surface':'literal symbols in individually retained source; generic naming/transforms are not excluded'}
checked=[lookup(ROOT/r['local_path']) for r in newfiles]+[lookup(p) for p in localpaths]
assert not any(r['declaration_candidates'] for r in checked)
assert all(not r['StringBox_or_wrapString_hits'] for r in checked[:len(newfiles)])
priorlookup=read(OLD/'direct-type-lookup.json')
save(EVIDENCE/'lookup-results.json',{'format':'s0-backend-type-1-lookup-v1','checked_saved_production_files':checked,
 'new_production_file_count':len(newfiles),'new_generator_production_file_count':7,
 'retained_source_readback_count':len(localpaths),'declaration_found':False,'exact_producer_transform_found':False,
 'inherited_RAM_observations':priorlookup['readonly_child_RAM_candidate_reads'],
 'RAM_boundary':'Inherited semver/deprecated observations have no retained source here; not new byte readback or completeness proof. Other unsaved child candidates are not counted as accepted source anchors.',
 'bounded_result':'not located in this specified set; not evidence of global absence or upstream build failure',
 'remaining_dependency':'Locate exact fixed StringBox/wrapString declaration, or exact source-producing generator/template/overlay with its input and selection conditions. Then original fields/methods/signature/nil-empty semantics; generated binding identity/ABI/build remains a separate later evidence layer.',
 'coverage_limit':'No complete module/repository/framework scan, source archive, fixture/test/asset/cert/key contents, local installed tools, generated headers or binaries inspected',
 'source_line_precision':{'old_lookup_consumer_line':48,'current_fixed_condition_line':47,'next_line48':'getDNSServerAddress call','old_sealed_receipt':'unchanged; new source reference points to actual47'}})

unknown={'status':'unverified','declaration':None,'members':None,'receiver_methods':None,
 'wrapString_signature':None,'wrapString_body':None,'nil_semantics':None,'empty_string_semantics':None,
 'exact_producer_template_or_transform':None,'selection_conditions_for_this_type':None}
addendum={'format':'s0-backend-type-1-addendum-v1','as_of_UTC':stamp(),'target':'libbox.StringBox / wrapString',
 'outcome':'fixed generator lineage and source selection path verified; target declaration/producer not located; B1 full direct-type closure unverified',
 'fixed_generator':lock,'original_contract':unknown,
 'known_getter_contract':{'receiver':'*tunOptions','name':'GetDNSMode','declared_output':'*StringBox','source_refs':['getter-interface','getter-implementation'],
  'call_argument_expression':'o.Options.DNSMode','call_argument_declared_type':'string','argument_type_source_refs':['getter-options','dns-string-field'],
  'result_context':'wrapString call returned by getter with declared *StringBox output; original helper signature is not inferred from the call'},
 'Apple_use':{'source_ref':'apple-consumer','guard':'options.getAutoRoute()','condition_line':47,'condition':'options.getDNSMode()!.value != LibboxDNSModeDisabled','next_line48':'getDNSServerAddress()','original_Go_member_mapping':'unverified; .value use is not member declaration','runtime_nil_result':'unverified; forced unwrap alone is no observed crash or nonnil guarantee'},
 'tool_selection':{'FindMobile_checked':'GOPATH/bin/gobind; gobind.exe on Windows','gomobile_invoked':'GoBinPath+/gomobile','gobind_selected':'exec.LookPath(gobind) when !buildN; literal otherwise',
  'same_gobind_identity':'unverified; source does not establish PATH target equals GOPATH/bin checked file','installed_gomobile_version':'unverified','installed_gobind_version':'unverified','source_refs':['module-pin','find-mobile','apple-build-invocation','path-gobind']},
 'generic_generator_conditions':{'source_refs':['apple-build-entry','apple-build-tags','apple-build-selection','target-package-load','package-environment','gobind-load-mode','reverse-binding-branch','type-handoff','generator-config','go-emitter-selection','objc-emitter-selection','go-stub-emitter','exported-type-selection','supported-type-selection','struct-proxy-emission','implicit-import'],
  'description':'Loaded existing exported named structs/interfaces enter binding generation; basic string support is not exact StringBox creation proof; conditional reverse-binding generation exists in inspected loader.',
  'pkg_errors_boundary':'ignored by inspected type handoff; no inference of successful type checking, generated ABI, or inevitable total build failure'},
 'generated_product_evidence':{'generated_header_or_binding': 'unverified','framework_binary_identity':'unverified','ABI':'unverified','type_check_or_build':'unverified','runtime':'unverified'},
 'frozen_acceptance':{'old_BACKEND1_manifest_sha256':OLD_MANIFEST,'B1_full_direct_type_closure':'unverified','native_libbox_handler_getter_counts':[34,27,7,20],'A4_partial_count':7,'R01_R13':'unchanged','U_M':'unchanged','new_platform_statuses':0,'total_record_owner':'T0; this package does not update main records'},
 'requirements':{'T1':'unverified: target declaration/exact producer missing','T2':'unverified: original members/helper/nil-empty semantics missing; fixed getter→Apple source use recorded','T3':'verified by metadata/frozen receipt, not platform implementation','T4':'see validation.json and manifest.json for final metadata audit'},
 'runtime_executed':0,'private_key_or_user_configuration_access':0,'files_deleted':0,
 'metadata_check_boundary':'Python reads/hashes JSON/source text only; no Go/Swift/generator/gomobile/core/macOS/resource/DB operation'}
save(EVIDENCE/'type-addendum.json',addendum)
print(f'one StringBox addendum; {len(refs)} specific source refs, {len(newfiles)} new production files; exact declaration/producer and B1 closure remain unverified')
