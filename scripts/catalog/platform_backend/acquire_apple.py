"""Selected official Apple-client production files; full commit/blob pinned."""
from common import *
from acquire import fetch
APPLE='742a6d5e25c9f4f8b91773f0f7e516c1c850e46b';TREE='643ec329d8561999a4be692a0fc8b5623248bec3'
FILES={
 'Library/Network/ExtensionPlatformInterface.swift':'c95bee6111c4433f07356c107cc2780f24c39a6b',
 'Library/Network/ExtensionProvider.swift':'388c9357ae323f9671783fe7758597ac617f2704',
 'Library/Network/ExtensionEnvironments.swift':'59be59a207069dbac196c0b7f4ce55fefa0c3cdf',
 'Library/Network/ConnectionOwnerLookup.swift':'d39a89d7a4e4b9f1c4242d360b5c2789c63c29b3',
 'Library/Network/Extension+Iterator.swift':'96f52f4cdd44214074ec3a64d2e27dcf4f2d63f1',
 'Extension/PacketTunnelProvider.swift':'fbeef8d7e8d6bcb5aa6390ee9fd0015765754d36',
 'SystemExtension/PacketTunnelProvider.swift':'8438dc362cfd722d06e7c57f5529dc01a2865679',
 'Library/Shared/ServiceSetup.swift':'39a88da381acbb1aaa060b0d4b00c1c4ef93f41f',
 '.gitmodules':'8117bd3f1eede94929dc82dbc160717af0fc38ea',
 '.gitignore':'f77c1a5ea4e25ddcd00ecc751c69735f398f5de7',
 'Makefile':'274323492752448d66f96edffe6374f518ae1782'}
def main():
 baseline();path,row=fetch('https://api.github.com/repos/SagerNet/sing-box-for-apple/git/commits/'+APPLE,'metadata/apple-client-commit.json','public-version-metadata','official App1.14.2 version-label commit, not a core/framework matching claim')
 commit=read(path);assert commit['sha']==APPLE and commit['tree']['sha']==TREE
 for name,identity in FILES.items():
  fetch('https://raw.githubusercontent.com/SagerNet/sing-box-for-apple/'+APPLE+'/'+name,'source/apple-client/'+name,'production-source' if name.endswith('.swift') else 'public-version-metadata','selected official production callback/lifecycle or precise framework/dependency gap metadata',identity)
 docs=['networkextension/neproxysettings/exceptionlist','networkextension/neproxysettings/excludesimplehostnames','networkextension/nepackettunnelprovider/packetflow','networkextension/netunnelprovider/settunnelnetworksettings(_:completionhandler:)']
 for name in docs:fetch('https://developer.apple.com/documentation/'+name+'.md','official-docs/'+name.replace('/','--').replace(':','')+'.md','official-document','NE proxy bypass distinction and public packet-flow/settings completion/ownership boundary')
 save(EVIDENCE/'apple-version-lock.json',{'repository':'SagerNet/sing-box-for-apple','client_commit':APPLE,'client_tree':TREE,'commit_date':commit['committer']['date'],
  'version_label_basis':commit['message'],'files_blob_pins':FILES,'target_core_version':'1.14.2','target_core_commit':BOX,'framework_core_match':'unverified; client version label does not pin ignored Libbox.xcframework or prove dependency/core identity',
  'dev_head_not_target':'d1224bb5081b3df5d0ecc55b1bd3d72ea6c60628 (1.15.0-alpha.10) is contrast only; not substituted'})
 print('11 selected full-commit Apple files, commit metadata and4 primary API documents acquired; matching core remains unverified')
if __name__=='__main__':main()
