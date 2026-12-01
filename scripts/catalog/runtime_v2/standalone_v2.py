"""Copy necessary modules AND complete bundle; isolated worker traps all other IO."""
import shutil,subprocess,sys
from common_v2 import *
MODULES=['format_contract','exact','reader','pins_v2','contract_v2','wire_v2','projection_v2','reader_v2']
WORKER=r'''import sys,os,json,hashlib,pathlib,types,dataclasses,inspect,collections,copy,functools,re,ast,time,statistics,resource,io
root=pathlib.Path(sys.argv[1]);modules=root/'modules';bundle=root/'bundle'
module_names=['format_contract','exact','reader','pins_v2','contract_v2','wire_v2','projection_v2','reader_v2']
bundle_names=json.loads(sys.argv[2])
files=[modules/(n+'.py') for n in module_names]+[bundle/n for n in bundle_names]
allowed={os.path.abspath(str(p)) for p in files};opened=[];blocked=[];forbidden=[]
def audit(event,args):
 if event=='open':
  path=args[0]
  if not isinstance(path,(str,bytes,os.PathLike)):
   forbidden.append({'event':event,'reason':'FD open not authorized'});raise PermissionError('FD open blocked')
  path=os.path.abspath(os.fsdecode(path))
  if path not in allowed:blocked.append(path);raise PermissionError('outside copied modules/bundle open blocked')
  mode=args[1]
  flags=args[2]
  writing=isinstance(mode,str) and any(c in mode for c in 'wax+')
  if isinstance(flags,int):writing|=(flags & os.O_ACCMODE)!=os.O_RDONLY or bool(flags & (os.O_CREAT|os.O_TRUNC|os.O_APPEND|os.O_EXCL))
  if writing:
   forbidden.append({'event':event,'reason':'write mode'});raise PermissionError('write blocked')
  opened.append(path)
 if event.startswith('socket.') or event in {'subprocess.Popen','os.system','os.posix_spawn','ctypes.dlopen','os.remove','os.rename','os.rmdir','os.mkdir'}:
  forbidden.append({'event':event});raise PermissionError('resource/process/filesystem mutation blocked')
sys.addaudithook(audit)
# Explicit source loaders avoid Python bytecode cache probing; only these fixed
# copied implementation modules are executed, never metadata/source paths.
origins={};t=time.perf_counter()
for n in module_names:
 p=modules/(n+'.py');raw=p.read_bytes();m=types.ModuleType(n);m.__file__=str(p);m.__package__='';sys.modules[n]=m
 exec(compile(raw,str(p),'exec'),m.__dict__);origins[n]={'path':str(p),'sha256':hashlib.sha256(raw).hexdigest(),'bytes':len(raw)}
 assert m.__file__==str(p) and sys.modules[n] is m
import_seconds=time.perf_counter()-t
C=sys.modules['reader_v2'].CatalogV2;t=time.perf_counter();c=C(bundle);load_seconds=time.perf_counter()-t
partial='sb142-e10ee46a11d2e91f2cb5cc83';plain='sb142-d78de114943f286bc6874064'
assert c.source_gap(partial) and c.occurrence_view(partial)['source_effect']['status']=='partial'
assert c.occurrence_view(plain)['source_effect']['status']=='no_additional_review'
assert len(c.index_view()['all_evidence_IDs'])==995 and len(c.factories())==75
f=c.factory_view(c.factory_id('inbounds','anytls'));assert len(f['effects']['field_views'])==len(f['legacy_factory_snapshot']['field_occurrence_ids'])
assert 'unfinished' in c.factory_draft_view(c.factory_id('outbounds','socks'))['legacy_unfinished_draft']['completion']
assert c.form_view(partial)['effects']['ordered_field_IDs']
assert c.legacy_source_snapshot('g03-claim-boundaries')
assert c.query_wire('occurrence',{'occurrence_id':partial})['value']['kind']=='object'
try:c.query_wire('occurrence',{'occurrence_id':partial,'agent_test_extra':True})
except sys.modules['reader'].CatalogError as e:assert 'exact argument keys' in str(e)
else:raise AssertionError('wire accepts schema-forbidden extra argument')
assert not blocked and not forbidden
positive_opens=list(opened)
fake=root/'Agent-inert-path-never-created.txt';probes=[]
for label,call in [('builtins.open',lambda:open(fake)),('io.open',lambda:io.open(fake)),('Path.read_text',lambda:fake.read_text()),('os.open',lambda:os.open(fake,os.O_RDONLY))]:
 try:call()
 except PermissionError as e:probes.append({'entry':label,'rejected':True,'reason':str(e)})
 else:raise AssertionError('trap accepted '+label)
assert len(blocked)==4 and not forbidden
outside_probe_blocked=list(blocked);control_forbidden=[]
for label,event,args in [
 ('allowed-file-write-flags','open',(str(bundle/'contract.json'),None,os.O_WRONLY|os.O_TRUNC)),
 ('allowed-file-create-flags','open',(str(bundle/'contract.json'),None,os.O_RDONLY|os.O_CREAT)),
 ('socket-audit','socket.__new__',()),('process-audit','subprocess.Popen',()),
 ('shell-audit','os.system',()),('dynamic-library-audit','ctypes.dlopen',()),
 ('filesystem-mutation-audit','os.remove',())]:
 try:sys.audit(event,*args)
 except PermissionError as e:control_forbidden.append({'entry':label,'event':event,'rejected':True,'reason':str(e),'synthetic_audit_only':True,'underlying_operation_executed':False})
 else:raise AssertionError('resource trap accepted '+label)
assert len(forbidden)==7 and len(blocked)==4
times=[]
for i in range(100):
 t=time.perf_counter();c.occurrence_view(partial);times.append(time.perf_counter()-t)
t=time.perf_counter();c.factory_view(c.factory_id('outbounds','socks'));factory_seconds=time.perf_counter()-t
assert len(blocked)==4 and len(forbidden)==7,'profiling reader phase swallowed a trap failure'
report={'result':'passed','isolated_python':bool(sys.flags.isolated),'no_bytecode':bool(sys.flags.dont_write_bytecode),
 'CWD':os.getcwd(),'copied_bundle':str(bundle),'module_origins':origins,'positive_open_count':len(positive_opens),
 'positive_unique_opens':sorted(set(positive_opens)),'positive_outside_opens':0,'trap_probe_rejections':probes,
 'synthetic_resource_write_control_rejections':control_forbidden,'actual_underlying_probe_resource_operations':0,
 'reader_phase_forbidden_attempts':0,'control_phase_outside_open_attempts':len(outside_probe_blocked),'control_phase_resource_write_attempts':len(forbidden),
 'reader_resource_process_write_attempts':0,'metadata_paths_inert':True,'legacy_four_file_pins':{n:hashlib.sha256((bundle/n).read_bytes()).hexdigest() for n in ['contract.json','pool.json','index.json','schema.json']},
 'Python_only_observations':{'module_import_seconds':import_seconds,'catalog_load_seconds':load_seconds,'lookup100_median_seconds':statistics.median(times),'lookup100_max_seconds':max(times),'socks_factory_view_seconds':factory_seconds,'max_RSS_bytes':resource.getrusage(resource.RUSAGE_SELF).ru_maxrss if sys.platform=='darwin' else resource.getrusage(resource.RUSAGE_SELF).ru_maxrss*1024},
 'SwiftUI_performance':'unverified','macOS_constructor_runtime_integration_GUI':'unverified'}
print(json.dumps(report,ensure_ascii=False))
'''
def main():
 iso=BUILD/'isolated-wire-final';assert not iso.exists(),'Keep prior isolation evidence; choose a new versioned directory if rerun'
 names=sorted(set(INPUTS)|{'contract-v2.json','review-index.json'})
 actual=sorted(str(p.relative_to(OUT)) for p in OUT.rglob('*') if p.is_file() or p.is_symlink())
 assert actual==names and len(names)==20,'only fixed complete twenty-file bundle'
 assert not OUT.is_symlink() and all(not p.is_symlink() for p in OUT.rglob('*')),'never follow a bundle symlink'
 assert all(not (CODE/(n+'.py')).is_symlink() for n in MODULES),'never follow a module symlink'
 (iso/'modules').mkdir(parents=True)
 for n in names:
  target=iso/'bundle'/n;target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(OUT/n,target)
 for n in MODULES:shutil.copyfile(CODE/(n+'.py'),iso/'modules'/(n+'.py'))
 (iso/'run.py').write_text(WORKER)
 result=subprocess.run([sys.executable,'-I','-B',str(iso/'run.py'),str(iso),__import__('json').dumps(names)],cwd=iso,capture_output=True,text=True,timeout=120)
 (BUILD/'standalone-wire-final-stdout.log').write_text(result.stdout);(BUILD/'standalone-wire-final-stderr.log').write_text(result.stderr)
 assert result.returncode==0,result.stderr
 report=__import__('json').loads(result.stdout)
 for n,r in report['module_origins'].items():assert r['sha256']==sha((CODE/(n+'.py')).read_bytes())
 assert all(p.startswith(str(iso)) for p in report['positive_unique_opens']) and report['isolated_python'] and report['no_bytecode']
 report['copied_fixed_file_names']=names;report['copied_fixed_file_count']=20
 save(EVIDENCE/'standalone-validation.json',report);print('Complete fixed20file bundle and8modules isolated;4outside-open and7synthetic resource/write controls rejected; reader phase zero outside/resource attempts')
if __name__=='__main__':main()
