"""Narrow primary-source acquisition, no archive/assets/core/test execution."""
import urllib.request,urllib.error,urllib.parse
from common import *
HOSTS={'raw.githubusercontent.com','api.github.com','developer.apple.com','sing-box.sagernet.org'}
def fetch(url,relative,kind,reason,expected_blob=None):
 parsed=urllib.parse.urlparse(url);assert parsed.scheme=='https' and parsed.hostname in HOSTS,'primary source only'
 assert not any(x in parsed.path.lower() for x in ['/archive/','.zip','.tar','/assets/','/testdata/','/fixtures/','/certificates/','/privatekeys/']),url
 destination=OUT/relative;assert destination.resolve().is_relative_to(OUT.resolve()) and not destination.is_symlink()
 registry=EVIDENCE/'acquisition.json';rows=read(registry) if registry.exists() else []
 existing=next((r for r in rows if r['url']==url and r['local_path']==str(destination.relative_to(ROOT))),None)
 if existing:
  assert destination.exists() and sha(destination.read_bytes())==existing['sha256'];return destination,existing
 started=stamp()
 try:
  request=urllib.request.Request(url,headers={'User-Agent':'macos-proxy-fixed-source-review','Accept':'application/vnd.github+json' if parsed.hostname=='api.github.com' else 'text/plain, application/json, text/markdown, */*'})
  with urllib.request.urlopen(request,timeout=30) as response:
   assert urllib.parse.urlparse(response.url).hostname in HOSTS,'redirect outside primary domains'
   data=response.read(2_000_001);assert len(data)<=2_000_000,'not a narrow source/document';data.decode('utf-8')
   headers={k:response.headers.get(k) for k in ['Content-Type','ETag','Last-Modified']};status=response.status;final_url=response.url
 except Exception as error:
  failures=EVIDENCE/'acquisition-failures.json';values=read(failures) if failures.exists() else []
  values.append({'URL':url,'started_UTC':started,'error_type':type(error).__name__,'error':str(error),'content_obtained':False});save(failures,values);raise
 if expected_blob:assert blob(data)==expected_blob,('exact Git source blob mismatch',url)
 if destination.exists():assert destination.read_bytes()==data,'protect preexisting acquisition'
 else:destination.parent.mkdir(parents=True,exist_ok=True);destination.write_bytes(data)
 row={'url':url,'final_URL':final_url,'acquired_UTC':started,'status':status,'headers':headers,'kind':kind,'reason':reason,
  'local_path':str(destination.relative_to(ROOT)),'bytes':len(data),'sha256':sha(data),'git_blob_sha1':blob(data) if kind in ['production-source','public-version-metadata'] else None,'expected_git_blob':expected_blob,
  'execution':'none; bytes/lines only','whole_repo_archive_assets_tests_material':'not fetched'}
 rows.append(row);save(registry,rows);return destination,row
def main():
 baseline()
 for name,identity in [('wifi.go','07c1390587a65a723e3e83ada38cea53acf10b99'),('wifi_stub.go','3bc776c876603505810974e2dc9cd48b809c8584')]:
  fetch('https://raw.githubusercontent.com/SagerNet/sing-box/'+BOX+'/common/settings/'+name,'source/sing-box/common/settings/'+name,'production-source','exact fixed Darwin official-executable Wi-Fi build/default branch; child checked tree blob',identity)
 docs=['networkextension/neproxysettings/matchdomains','networkextension/nednssettings/matchdomains','networkextension/nepackettunnelnetworksettings','technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers']
 for path in docs:
  file=path.replace('/','--')+'.md';fetch('https://developer.apple.com/documentation/'+path+'.md','official-docs/'+file,'official-document','primary current Apple API scope/semantic boundary; browser JS-only fallback')
 print('2 fixed production files and4 primary Apple Markdown documents retained')
if __name__=='__main__':main()
