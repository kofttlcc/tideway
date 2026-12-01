"""Bounded official Apple documentation receipt; no device inspection."""
from common import BUILD,EVIDENCE,read,save,sha,now
from acquire import get
DOCS=[
 ('TN3134','technotes/tn3134-network-extension-provider-deployment','b4a7e46a55196f3a48b5b6c2abf71605e5f9e80f8de59e208093c63cc49f2163'),
 ('NetworkExtensionEntitlement','bundleresources/entitlements/com.apple.developer.networking.networkextension','a5e2661003f07c687cf7512360b75a7358fda73bfeca58f892cc83e015fd317a'),
 ('SystemExtensionInstallEntitlement','bundleresources/entitlements/com.apple.developer.system-extension.install','0aec9440d6146124b7ed5e8fe6055cb6aa11b4875fbabddaf30c8f307c50feef'),
 ('SMAppServiceRegister','servicemanagement/smappservice/register()','407cdbf48962f0245a927545b59db54f2c6d211c5a3c7c87fbfa04cb663fc72c'),
 ('SMAppServiceDaemon','servicemanagement/smappservice/daemon(plistname:)','8f0608d57b9fbd7733fe514dc2bdc5122e1189494903cb39236bf3321ca24ef8')]
def main():
 receipt=read(EVIDENCE/'official-Apple-documents.json');rows={r['name']:r for r in receipt['sources']}
 for name,slug,expected in DOCS:
  p=BUILD/'official-documents'/(name+'.md');url='https://developer.apple.com/documentation/'+slug+'.md'
  d=p.read_bytes() if p.exists() else get(url,1024*1024)
  assert sha(d)==expected,'Official document changed since child review: '+name
  if not p.exists():p.write_bytes(d)
  if name not in rows:rows[name]={'name':name,'url':url,'path':str(p),'sha256':sha(d),'bytes':len(d),'as_of':now()}
 receipt['sources']=list(rows.values());receipt['device_permissions_entitlements_signing_helper_status']='unverified; official prerequisites only'
 save(EVIDENCE/'official-Apple-documents.json',receipt);print(len(rows),'official Apple documents preserved/read back')
if __name__=='__main__':main()
