"""Resolve official core gitlink versus App label and conditional CI checkout."""
from common import *
from acquire import fetch
from acquire_apple import APPLE,FILES as FIRST
from acquire_selected import FILES as SECOND
CORE_APPLE='9f828a26c8ef437ffc0660693acf794a1649bd5e'
MORE={
 'SFM.System/StandaloneApplicationDelegate.swift':'8f4b9029b88b1324640de253ff3920f5a731e81a',
 'SystemExtension/main.swift':'5b415e814560a135cd7a6a379b783348649067a5',
 'Library/Network/UserServiceEndpointPublisher.swift':'10f7d8ca4a204b1f3c8fe67c705ff8c63abce6f9'}
CORE_FILES={'.gitmodules':'cc95289e11337c1ceb057c3561822d0aa70a3933','.github/workflows/build.yml':'15d115b93ebcef1871032e24b6c6065d9197c0cf',
 'adapter/tailscale.go':'7e577473d4a2e8e7ec1de7e11039eefbc152d0e9','adapter/neighbor.go':'3115b2935da48fa5fff3a4d03c0cf14a26715881',
 'experimental/libbox/ssh_shell.go':'237b9c90525e79ece5765c25df7b656643559793','protocol/bridge/service_darwin.go':'b280d54bc670f044194a59f03282a13e310b26f7'}
def main():
 baseline()
 # Earlier concurrent acquisition lost one registry entry, not its retained
 # document. Re-fetch that one immutable recorded body sequentially and compare.
 name='networkextension/netunnelprovider/settunnelnetworksettings(_:completionhandler:)'
 fetch('https://developer.apple.com/documentation/'+name+'.md','official-docs/'+name.replace('/','--').replace(':','')+'.md','official-document','restore missing receipt sequentially; previous document bytes must match')
 link,_=fetch('https://api.github.com/repos/SagerNet/sing-box/contents/clients/apple?ref='+BOX,'metadata/core-apple-gitlink.json','public-version-metadata','exact core checkout pins official Apple submodule, independent of marketing label')
 assert read(link)['type']=='submodule' and read(link)['sha']==CORE_APPLE
 commit,_=fetch('https://api.github.com/repos/SagerNet/sing-box-for-apple/git/commits/'+CORE_APPLE,'metadata/core-pinned-apple-commit.json','public-version-metadata','exact official client gitlink commit and parent')
 assert read(commit)['sha']==CORE_APPLE and read(commit)['parents'][0]['sha']==APPLE
 tree_id=read(commit)['tree']['sha']
 tree,_=fetch('https://api.github.com/repos/SagerNet/sing-box-for-apple/git/trees/'+tree_id+'?recursive=1','metadata/core-pinned-apple-tree-by-tree-id.json','public-version-metadata','exact tree object rather than commitish alias; metadata only validates selected production blobs')
 t=read(tree);assert t['sha']=='9c83047dcdfeae0cb60fa23b2d9e5cb89685f465' and not t['truncated'];entries={r['path']:r for r in t['tree']}
 correlations=[]
 for name,identity in FIRST.items()|SECOND['apple-client'].items()|MORE.items():
  assert entries[name]['type']=='blob',('selected path is not source blob',name)
  actual=entries[name]['sha']
  path,row=fetch('https://raw.githubusercontent.com/SagerNet/sing-box-for-apple/'+CORE_APPLE+'/'+name,'source/apple-core-client/'+name,'production-source' if name.endswith('.swift') else 'public-version-metadata','official core gitlink exact source; independently compare marketing snapshot, never copy its manifest hash',actual)
  correlations.append({'path':name,'core_gitlink_commit':CORE_APPLE,'App_version_label_commit':APPLE,'git_blob_sha1':actual,'version_label_git_blob_sha1':identity,'same_selected_source_blob':actual==identity,'local_path':row['local_path']})
 for name,identity in CORE_FILES.items():fetch('https://raw.githubusercontent.com/SagerNet/sing-box/'+BOX+'/'+name,'source/sing-box/'+name,'public-version-metadata' if name in ['.gitmodules','.github/workflows/build.yml'] else 'production-source','precise submodule/build recipe and callback return-object/FD ownership',identity)
 save(EVIDENCE/'core-source-correlation.json',{'core_commit':BOX,'client_gitlink_commit':CORE_APPLE,'client_tree':t['sha'],'client_gitlink_parent_is_marketing142':True,'selected_source_blob_correlations':correlations,
  'source_level_correlation':'verified core gitlink and exact selected source blobs','recipe_condition':'build.yml1356–1365 stable non-dispatch checks out main; testing checks out dev; only other/pinned ref conditions retain gitlink',
  'framework_and_released_binary_provenance':'unverified; no archive/framework/binary acquired or built','native_custom_Options_consumer_and_partial5':'not selected/implemented; no A4 status rewritten'})
 print('Official core gitlink plus20 exact client blobs and6 precise core metadata/ownership sources retained; recipe branch overrides preserved')
if __name__=='__main__':main()
