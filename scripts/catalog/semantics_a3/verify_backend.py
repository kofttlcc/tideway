"""Fixed-source/readback gates for backend comparison, never calls backend."""
from common import ROOT,BASE,OUT,EVIDENCE,COMMIT,SING,read,save,sha,blob,production
from verify import require

def main():
 b=read(EVIDENCE/'backend-review.json');locks=read(OUT/'dependency-lock.json')['repositories']
 trees={'sing-box':read(BASE/'metadata/root-tree.json'),'sing':read(BASE/'dependency/sing-tree.json')}
 for repo in locks:
  if repo not in trees:trees[repo]=read(OUT/'metadata'/repo/'tree.json')
 blobs={repo:{x['path']:x['sha'] for x in tree['tree'] if x['type']=='blob'} for repo,tree in trees.items()}
 for a in b['source']:
  p=ROOT/a['local_path'];d=p.read_bytes();ls=d.decode().splitlines();repo=a['repository']
  fixed=COMMIT if repo=='sing-box' else SING if repo=='sing' else locks[repo]['commit']
  require(production(a['path']) and not p.is_symlink(),'backend fixed production path')
  require(a['commit']==fixed and sha(d)==a['sha256'] and blob(d)==a['git_blob_sha1']==blobs[repo][a['path']],'backend source hash/tree/commit')
  require(a['excerpt']=='\n'.join(ls[a['line_start']-1:a['line_end']]),'backend line readback')
  require('/blob/'+fixed+'/'+a['path']+'#L'+str(a['line_start']) in a['url'],'backend exact source URL')
 require(set(b['refs'].values())==set(range(len(b['source']))),'backend source index coverage')
 for fact in b['facts']:require(fact['refs'] and all(x in b['refs'] for x in fact['refs']),'backend fact reference coverage')
 def text(ref):return b['source'][b['refs'][ref]]['excerpt']
 checks={
  'check_vs_start_writer':('PlatformLogWriter: s' in text('daemon_options') and 'PlatformLogWriter' not in text('daemon_options').split('func (s *StartedService) FormatConfig')[0]),
  'cache_force':('experimentalOptions.CacheFile.Enabled || options.PlatformLogWriter != nil' in text('cache_force')),
  'cache_constructor_not_open':('path = "cache.db"' in text('cache_constructor') and 'bbolt.Open' not in text('cache_constructor')),
  'cache_initialize_persistence':all(v in text('cache_start') for v in ['os.O_CREATE','bbolt.Open','filemanager.Remove','db.Batch']),
  'cache_normal_close_handle':('return db.Close()' in text('cache_close') and 'Remove(' not in text('cache_close')),
  'snapshot_pre_start':text('snapshot_call').index('saveConfigSnapshot(configContent)')<text('snapshot_call').index('s.StartedService.StartOrReloadService'),
  'snapshot_raw_fixed_path_requested_mode':all(v in text('snapshot_save') for v in ['sBasePath, "configuration.json"','[]byte(configContent), 0o666','chownReport(snapshotPath)']),
  'snapshot_copy_skips_and_unchecked_write':all(v in text('snapshot_copy') for v in ['os.ReadFile(snapshotPath)','bytes.TrimSpace(content)','os.WriteFile(filePath, content, 0o666)','os.MkdirAll(path, 0o777)','os.Chown(path, sUserID, sGroupID)']),
  'snapshot_OOM_copy':('copyConfigSnapshot(directory)' in text('snapshot_oom')),
  'close_receipt_ignores_error':all(v in text('close_receipt') for v in ['_ = instance.Close()','ServiceStatus_IDLE','return nil']),
  'dup_before_native_new':text('libbox_tun').index('dupFd, err := dup(int(tunFd))')<text('libbox_tun').index('return tun.New(*options)'),
  'supplied_fd_configure_error_no_local_close':('tunFd = options.FileDescriptor\n\t\terr := configure' in text('darwin_tun') and 'if err != nil {\n\t\t\treturn nil, err\n\t\t}\n\t}\n\tnativeTun' in text('darwin_tun')),
  'sole_core_runtime_unverified':b['sole_core_constraint'] and b['core_invocations']==0 and b['runtime']==b['R01_S4_S6']=='unverified'}
 require(all(checks.values()),'backend critical source assertion: '+str([k for k,v in checks.items() if not v]))
 drift=[]
 for a in b['app_observations']:
  d=(ROOT/a['snapshot']).read_bytes();ls=d.decode().splitlines()
  require(sha(d)==a['sha256'] and a['excerpt']=='\n'.join(ls[a['line_start']-1:a['line_end']]),'preserved App source observation readback')
  current=sha((ROOT/a['path']).read_bytes());drift.append({'path':a['path'],'snapshot_sha256':a['sha256'],'current_sha256':current,'matches_snapshot':current==a['sha256'],'owner':'T1-B; allowed concurrent drift, observations never overwritten'})
 baseline=read(EVIDENCE/'baseline.json')
 for p in b['patches']:require(p['sha256']==sha((ROOT/p['path']).read_bytes())==baseline['protected'][p['path']],'protected patch changed')
 docs=read(EVIDENCE/'official-Apple-documents.json')
 for d in docs['sources']:require(sha(__import__('pathlib').Path(d['path']).read_bytes())==d['sha256'],'Apple document receipt readback')
 save(EVIDENCE/'backend-validation.json',{'result':'passed','fixed_source_anchors':len(b['source']),'critical_source_assertions':checks,'app_snapshot_readbacks':len(drift),'current_App_source_drift':drift,'protected_patches_unchanged':2,'official_documents_read_back':len(docs['sources']),'runtime_and_actual_permissions':'unverified','claim':'Fixed production/source snapshot only; no fd/TUN/helper/config/report/DB access or execution'})
 print(len(b['source']),'backend anchors;',len(checks),'critical assertions passed')

if __name__=='__main__':main()
