"""Additional individually confirmed production/version source for the decision."""
from common import *
from acquire import fetch
from acquire_apple import APPLE
FILES={
 'apple-client':{
  'sing-box.xcodeproj/project.pbxproj':'1d23205c8313ed0ade6c840aebb7f30f444d71c2',
  'Library/Shared/Variant.swift':'5d6f878e10f9059b9f08981a621795072640f6c0',
  'Library/Network/RootHelperXPC.swift':'0d58a5b0c7aa5947bd2e2d5cc22763a6f16aee76',
  'Library/Network/UserServiceXPC.swift':'a0e52002d0e35efc10581a23723bcf89b4bb9cd8',
  'HelperService/RootHelperService.swift':'3bf8d593aaa16f476ae90fdb358a3548295f5c87',
  'HelperService/main.swift':'b48463f86b998e8fd25d3453cd048f1393f5bbf2'},
 'sing-box':{
  'cmd/internal/build_libbox/main.go':'5b2d9e28f3901b673b900c36e0f538b1d11fc834',
  'cmd/internal/update_apple_version/main.go':'cbfd550792a1cf656a1561566839ce902958fdbf',
  'Makefile':'949248a4407926cd055a0cd773f239c9eb7a133f'}}
def main():
 baseline()
 for repository,files in FILES.items():
  github='sing-box-for-apple' if repository=='apple-client' else 'sing-box';commit=APPLE if repository=='apple-client' else BOX
  for name,identity in files.items():fetch('https://raw.githubusercontent.com/SagerNet/'+github+'/'+commit+'/'+name,'source/'+repository+'/'+name,'public-version-metadata' if name.endswith('.pbxproj') or name=='Makefile' else 'production-source','exact individually confirmed selector/helper/build provenance for backend selection',identity)
 print('9 necessary selected selector/helper/version/build source files pinned')
if __name__=='__main__':main()
