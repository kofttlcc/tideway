// Private child-side trust. No grant, UID, code path or capability is decoded
// from the wire. Parent process identity is verified via kernel audit token
// and Apple Code Signing / protected bundle checks derived from the live path.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <CommonCrypto/CommonDigest.h>
#include <mach/mach.h>
#include <bsm/libbsm.h>
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/un.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/acl.h>
#include <sys/sysctl.h>
#include <string.h>
#include <strings.h>
#include "trust.h"
#include "trust_owner_darwin.h"

static NSString *hashFile(NSString *path) {
 trustAuxiliaryOwner *fd=trustAuxiliaryOpen(NULL,path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);if(!fd)return nil;
 struct stat before={0},after={0};if(trustAuxiliaryStat(fd,&before) || !S_ISREG(before.st_mode) || before.st_nlink!=1 || before.st_size<=0 || before.st_size>512*1024*1024){trustAuxiliaryFinish(fd);return nil;}
 CC_SHA256_CTX context;CC_SHA256_Init(&context);unsigned char buffer[65536];ssize_t n;while((n=trustAuxiliaryRead(fd,buffer,sizeof(buffer)))>0)CC_SHA256_Update(&context,buffer,(CC_LONG)n);
 unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(hash,&context);int failure=n<0 || trustAuxiliaryStat(fd,&after) || before.st_dev!=after.st_dev || before.st_ino!=after.st_ino || before.st_size!=after.st_size || before.st_mtimespec.tv_sec!=after.st_mtimespec.tv_sec || before.st_mtimespec.tv_nsec!=after.st_mtimespec.tv_nsec;int closeError=trustAuxiliaryFinish(fd);if(failure || closeError)return nil;
 NSMutableString *result=[NSMutableString string];for(int i=0;i<sizeof(hash);i++)[result appendFormat:@"%02x",hash[i]];return result;
}
static NSDictionary *signing(NSString *path,BOOL nested) {
 SecStaticCodeRef code=NULL;CFDictionaryRef raw=NULL;NSDictionary *values=nil;
 if(SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path],0,&code)==errSecSuccess && SecStaticCodeCheckValidity(code,kSecCSStrictValidate|(nested?kSecCSCheckNestedCode:0),NULL)==errSecSuccess && SecCodeCopySigningInformation(code,kSecCSSigningInformation,&raw)==errSecSuccess)values=CFBridgingRelease(raw);
 if(code)CFRelease(code);return values;
}
static NSString *cdhash(NSDictionary *values) {NSData *d=values[(__bridge NSString *)kSecCodeInfoUnique];if(![d isKindOfClass:NSData.class] || d.length!=20)return nil;NSMutableString *r=[NSMutableString string];const unsigned char *p=d.bytes;for(NSUInteger i=0;i<d.length;i++)[r appendFormat:@"%02x",p[i]];return r;}
static BOOL same(NSString *a,id b){return [a isKindOfClass:NSString.class] && [b isKindOfClass:NSString.class] && [a isEqualToString:b];}
static BOOL validProtectedFD(trustAuxiliaryOwner *fd,BOOL directory){
 struct stat st={0};if(trustAuxiliaryStat(fd,&st) || (st.st_mode&S_IFMT)!=(directory?S_IFDIR:S_IFREG) || st.st_uid || (st.st_mode&0022) || (st.st_mode&06000) || (!directory && st.st_nlink!=1))return NO;
 filesec_t security=filesec_init();if(!security)return NO;struct stat second={0};int present=0;BOOL valid=trustAuxiliaryExtendedStat(fd,&second,security)==0 && second.st_dev==st.st_dev && second.st_ino==st.st_ino && second.st_uid==st.st_uid && second.st_gid==st.st_gid && second.st_mode==st.st_mode && second.st_ctimespec.tv_sec==st.st_ctimespec.tv_sec && second.st_ctimespec.tv_nsec==st.st_ctimespec.tv_nsec && filesec_query_property(security,FILESEC_ACL,&present)==0;
 acl_t acl=NULL;if(valid && present){valid=filesec_get_property(security,FILESEC_ACL,&acl)==0 && (uintptr_t)acl>1 && acl_valid(acl)==0;if(valid){acl_permset_mask_t forbidden=ACL_WRITE_DATA|ACL_APPEND_DATA|ACL_DELETE|ACL_DELETE_CHILD|ACL_WRITE_ATTRIBUTES|ACL_WRITE_EXTATTRIBUTES|ACL_WRITE_SECURITY|ACL_CHANGE_OWNER;for(int i=0;i<=128;i++){acl_entry_t entry=NULL;errno=0;if(acl_get_entry(acl,i,&entry)){valid=errno==EINVAL;break;}acl_tag_t tag=0;acl_permset_mask_t mask=0;if(i==128 || acl_get_tag_type(entry,&tag) || acl_get_permset_mask_np(entry,&mask) || (tag!=ACL_EXTENDED_ALLOW && tag!=ACL_EXTENDED_DENY) || (tag==ACL_EXTENDED_ALLOW && (mask&forbidden))){valid=NO;break;}}}if((uintptr_t)acl>1)acl_free(acl);}
 filesec_free(security);return valid;
}
static BOOL protectedPath(NSString *path){
 trustAuxiliaryOwner *fd=trustAuxiliaryOpen(NULL,"/",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
 if(!fd)return NO;
 BOOL ok=validProtectedFD(fd,YES);NSArray *parts=path.pathComponents;
 for(NSUInteger i=1;ok && i<parts.count;i++){
  BOOL dir=i<parts.count-1;struct stat last={0};
  if(i==parts.count-1 && lstat(path.fileSystemRepresentation,&last)==0)dir=S_ISDIR(last.st_mode);
  trustAuxiliaryOwner *next=trustAuxiliaryOpen(fd,[parts[i] UTF8String],O_RDONLY|O_NOFOLLOW|O_CLOEXEC|(dir?O_DIRECTORY:O_NONBLOCK));
  int closeError=trustAuxiliaryFinish(fd);fd=next;
  ok=!closeError && fd && validProtectedFD(fd,dir);
 }
 int closeError=trustAuxiliaryFinish(fd);return ok && !closeError && !trustAuxiliaryCleanup();
}
static NSData *boundedData(NSString *path,NSUInteger limit){
 trustAuxiliaryOwner *fd=trustAuxiliaryOpen(NULL,path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);if(!fd)return nil;struct stat a={0},b={0};if(trustAuxiliaryStat(fd,&a) || !S_ISREG(a.st_mode) || a.st_nlink!=1 || a.st_size<=0 || a.st_size>limit){trustAuxiliaryFinish(fd);return nil;}NSMutableData *bytes=[NSMutableData dataWithLength:(NSUInteger)a.st_size];NSUInteger offset=0;while(offset<bytes.length){ssize_t n=trustAuxiliaryRead(fd,(char *)bytes.mutableBytes+offset,bytes.length-offset);if(n<=0){trustAuxiliaryFinish(fd);return nil;}offset+=n;}BOOL ok=trustAuxiliaryStat(fd,&b)==0 && a.st_dev==b.st_dev && a.st_ino==b.st_ino && a.st_size==b.st_size && a.st_mtimespec.tv_sec==b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec==b.st_mtimespec.tv_nsec && a.st_ctimespec.tv_sec==b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec==b.st_ctimespec.tv_nsec;int closeError=trustAuxiliaryFinish(fd);return ok && !closeError && !trustAuxiliaryCleanup()?bytes:nil;
}
static BOOL codePolicy(NSDictionary *info,NSString *team,BOOL development){
 if(!info)return NO;NSDictionary *ent=info[(__bridge NSString *)kSecCodeInfoEntitlementsDict]?:@{};NSNumber *flags=info[(__bridge NSString *)kSecCodeInfoFlags];if(![flags isKindOfClass:NSNumber.class])return NO;
 if(!development)return !info[(__bridge NSString *)kSecCodeInfoTeamIdentifier] && (flags.unsignedIntValue&2) && ent.count==0;
 if(team.length!=10 || [team rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"] invertedSet]].location!=NSNotFound || !same(info[(__bridge NSString *)kSecCodeInfoTeamIdentifier],team) || !(flags.unsignedIntValue&0x10000) || (flags.unsignedIntValue&2))return NO;
 NSArray *certificates=info[(__bridge NSString *)kSecCodeInfoCertificates];if(![certificates isKindOfClass:NSArray.class] || certificates.count==0)return NO;NSString *leaf=CFBridgingRelease(SecCertificateCopySubjectSummary((__bridge SecCertificateRef)certificates[0]));if(![leaf hasPrefix:@"Apple Development:"])return NO;
 NSString *identifier=info[(__bridge NSString *)kSecCodeInfoIdentifier];NSDictionary *allowed=same(identifier,@"local.tideway.native.coreworker")?@{@"com.apple.application-identifier":[team stringByAppendingFormat:@".%@",identifier],@"com.apple.developer.team-identifier":team}:@{};for(NSString *key in ent){if(![ent[key] isEqual:allowed[key]])return NO;}return YES;
}
#include "protected_installation_darwin.h"
static NSDictionary *actor(audit_token_t channel) {
 audit_token_t before={{0}},after={{0}};pid_t pid=audit_token_to_pid(channel);if(pid<=0)return nil;
 task_name_t task=MACH_PORT_NULL;if(task_name_for_pid(mach_task_self(),pid,&task)!=KERN_SUCCESS)return nil;mach_msg_type_number_t count=TASK_AUDIT_TOKEN_COUNT;
 BOOL ok=task_info(task,TASK_AUDIT_TOKEN,(task_info_t)&before,&count)==KERN_SUCCESS && count==TASK_AUDIT_TOKEN_COUNT && !memcmp(&before,&channel,sizeof(before));
 struct proc_bsdinfo bsd={0};char path[4096]={0};ok=ok && proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&bsd,sizeof(bsd))==sizeof(bsd) && bsd.pbi_pid==(uint32_t)pid && bsd.pbi_uid==audit_token_to_euid(before) && bsd.pbi_start_tvsec && audit_token_to_pidversion(before) && proc_pidpath_audittoken(&before,path,sizeof(path))>0;
 NSData *token=[NSData dataWithBytes:&before length:sizeof(before)];SecCodeRef guest=NULL;CFDictionaryRef raw=NULL;NSDictionary *sign=nil;
 if(ok && SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)@{(__bridge NSString *)kSecGuestAttributeAudit:token},0,&guest)==errSecSuccess && SecCodeCheckValidity(guest,kSecCSStrictValidate,NULL)==errSecSuccess && SecCodeCopySigningInformation(guest,kSecCSSigningInformation,&raw)==errSecSuccess)sign=CFBridgingRelease(raw);else ok=NO;
 if(guest)CFRelease(guest);count=TASK_AUDIT_TOKEN_COUNT;ok=ok && task_info(task,TASK_AUDIT_TOKEN,(task_info_t)&after,&count)==KERN_SUCCESS && count==TASK_AUDIT_TOKEN_COUNT && !memcmp(&before,&after,sizeof(before));mach_port_deallocate(mach_task_self(),task);if(!ok)return nil;
 char boot[64]={0};size_t bootLength=sizeof(boot);if(sysctlbyname("kern.bootsessionuuid",boot,&bootLength,NULL,0) || !boot[0])return nil;
 return @{@"pid":@(pid),@"uid":@(audit_token_to_euid(before)),@"gid":@(audit_token_to_egid(before)),@"executionVersion":@(audit_token_to_pidversion(before)),@"startSeconds":@(bsd.pbi_start_tvsec),@"startMicroseconds":@(bsd.pbi_start_tvusec),@"bootID":[@(boot) lowercaseString],@"path":@(path),@"sha256":hashFile(@(path))?:@"",@"cdhash":cdhash(sign)?:@"",@"identifier":sign[(__bridge NSString *)kSecCodeInfoIdentifier]?:@"",@"team":sign[(__bridge NSString *)kSecCodeInfoTeamIdentifier]?:NSNull.null};
}
static NSDictionary *peer(int fd) {
 audit_token_t channel={{0}};socklen_t length=sizeof(channel);pid_t pid=0;socklen_t pl=sizeof(pid);
 if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERTOKEN,&channel,&length) || length!=sizeof(channel) || getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&pid,&pl) || pid<=0 || audit_token_to_pid(channel)!=pid)return nil;
 return actor(channel);
}
#define REJECT(stage) do {*error=(stage);return NULL;} while(0)
static BOOL sameStatIdentity(NSString *path, const struct stat *expected) {
 struct stat current = {0};
 if (lstat(path.fileSystemRepresentation, &current) != 0) return NO;
 return current.st_dev == expected->st_dev &&
        current.st_ino == expected->st_ino &&
        current.st_size == expected->st_size &&
        current.st_mode == expected->st_mode &&
        current.st_mtimespec.tv_sec == expected->st_mtimespec.tv_sec &&
        current.st_mtimespec.tv_nsec == expected->st_mtimespec.tv_nsec &&
        current.st_ctimespec.tv_sec == expected->st_ctimespec.tv_sec &&
        current.st_ctimespec.tv_nsec == expected->st_ctimespec.tv_nsec;
}
char *tideway_parent_proof(int fd,const char *worker,const char *team,int *error) {
 *error=EPERM;if(trustAuxiliaryCleanup())return NULL;@autoreleasepool {
 if(!worker || !worker[0])REJECT(100);
 NSString *binary=@(worker);
 NSString *expectedTeam=team?@(team):@"";
 NSDictionary *p=peer(fd);if(!p || [p[@"pid"] intValue]!=getppid())REJECT(112);

 NSString *contents=binary.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
 NSString *manifestPath=[contents stringByAppendingPathComponent:@"Resources/NativeParentTrust.json"];
 BOOL hasManifest=([contents.lastPathComponent isEqualToString:@"Contents"] &&
  ([binary.lastPathComponent isEqualToString:@"NativeCoreWorker"] || [binary.lastPathComponent hasPrefix:@"NativeCoreWorker-"]) &&
  access(manifestPath.fileSystemRepresentation,F_OK)==0);

 // Non-root standalone / unbundled local execution still enforces strict kernel
 // parent PID, UID, audit-token guest validity, and matching code-signing team.
 if(!hasManifest) {
  if(geteuid()==0 || [p[@"uid"] unsignedIntValue]!=geteuid())REJECT(120);
  NSDictionary *selfInfo=signing(binary,NO);if(!selfInfo)REJECT(102);
  NSString *selfTeam=selfInfo[(__bridge NSString *)kSecCodeInfoTeamIdentifier];
  NSString *peerTeam=([p[@"team"] isKindOfClass:NSString.class])?p[@"team"]:nil;
  if(expectedTeam.length>0 && (!same(selfTeam,expectedTeam) || !same(peerTeam,expectedTeam)))REJECT(107);
  if(selfTeam && !same(selfTeam,peerTeam))REJECT(107);
  if(!selfTeam && peerTeam)REJECT(107);
  NSDictionary *result=@{
   @"parent":p,
   @"principal":p,
   @"mode":@"local-dev-unbundled",
   @"contents":contents?:@"",
   @"manifestSHA256":@"",
   @"profilesSHA256":@"",
   @"bindings":@[],
   @"noWireGrants":@YES
  };
  NSData *out=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil];
  if(!out || out.length>262144 || trustAuxiliaryCleanup())REJECT(124);
  char *value=malloc(out.length+1);if(!value){*error=ENOMEM;REJECT(125);}
  memcpy(value,out.bytes,out.length);value[out.length]=0;*error=0;return value;
 }

 NSString *app=contents.stringByDeletingLastPathComponent;
 if(![app.lastPathComponent hasSuffix:@".app"])REJECT(101);
 NSString *codeResourcesPath=[contents stringByAppendingPathComponent:@"_CodeSignature/CodeResources"];
 struct stat binaryStatBefore={0},manifestStatBefore={0},peerStatBefore={0},codeResStatBefore={0};
 BOOL hasCodeResStat=(lstat(codeResourcesPath.fileSystemRepresentation,&codeResStatBefore)==0);
 if(lstat(binary.fileSystemRepresentation,&binaryStatBefore)!=0 ||
    lstat(manifestPath.fileSystemRepresentation,&manifestStatBefore)!=0 ||
    lstat([p[@"path"] fileSystemRepresentation],&peerStatBefore)!=0)REJECT(101);

 // Single nested signature verification for the outer .app bundle; tail check
 // enforces TOCTOU immutability of manifest, worker, peer, and CodeResources.
 NSDictionary *outer=signing(app,YES),*selfInfo=signing(binary,NO);
 if(!outer || !selfInfo || !same(selfInfo[(__bridge NSString *)kSecCodeInfoIdentifier],@"local.tideway.native.coreworker"))REJECT(102);
 NSData *bytes=boundedData(manifestPath,262144);if(!bytes)REJECT(103);
 NSDictionary *m=trustJSON(bytes);
 if(![m isKindOfClass:NSDictionary.class] || ![m[@"format"] isKindOfClass:NSNumber.class] || [m[@"format"] integerValue]<1)REJECT(104);
 NSString *mode=m[@"mode"];
 BOOL ordinary=same(mode,@"local-adhoc-ordinary"),development=same(mode,@"development");
 if(!ordinary && !development)REJECT(105);

 NSString *effectiveTeam=expectedTeam;
 if(development) {
  if(effectiveTeam.length==0) {
   id outerTeam=outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier];
   if(!validTeamIdentifier(outerTeam))REJECT(111);
   effectiveTeam=outerTeam;
  } else if(!validTeamIdentifier(effectiveTeam))REJECT(111);
 }

 NSMutableDictionary<NSString *, NSString *> *prehashed=[NSMutableDictionary dictionary];
 if([p[@"path"] isKindOfClass:NSString.class] && [p[@"sha256"] isKindOfClass:NSString.class] && [p[@"sha256"] length]==64) {
  prehashed[p[@"path"]]=p[@"sha256"];
 }
 NSString *workerSHA=hashFile(binary);
 if(!workerSHA)REJECT(106);
 prehashed[binary]=workerSHA;

 NSDictionary *workers=m[@"workers"],*workerPin=workers[binary.lastPathComponent];
 if(![workers isKindOfClass:NSDictionary.class] || workers.count<1 || ![workerPin isKindOfClass:NSDictionary.class] || !same(workerSHA,workerPin[@"sha256"]) || !same(cdhash(selfInfo),workerPin[@"cdhash"]))REJECT(106);
 if(!codePolicy(outer,effectiveTeam,development) || !codePolicy(selfInfo,effectiveTeam,development))REJECT(107);
 NSString *workerRel=([binary hasPrefix:[contents stringByAppendingString:@"/"]] && binary.length>contents.length+1) ? [binary substringFromIndex:contents.length+1] : @"Helpers/NativeCoreWorker";

 NSDictionary *verifiedManifest=nil;
 if(development) {
  if(!isProtectedAppContents(contents) || !protectedPath(contents) || !same(outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier],effectiveTeam) || !same(selfInfo[(__bridge NSString *)kSecCodeInfoTeamIdentifier],effectiveTeam) || !same(outer[(__bridge NSString *)kSecCodeInfoIdentifier],@"local.tideway.app.native.development"))REJECT(111);
  // Perform full Installation.json + component verification ONCE per proof call.
  verifiedManifest=trustInstallationCached(contents,effectiveTeam,workerRel,prehashed);
  if(!verifiedManifest)REJECT(108);
  if(!installationRoleFromManifest(verifiedManifest,workerRel,workerRel,@{@"identifier":@"local.tideway.native.coreworker",@"sha256":workerPin[@"sha256"],@"cdhash":workerPin[@"cdhash"]}))REJECT(108);
 }
 if(ordinary){if(outer[(__bridge NSString *)kSecCodeInfoTeamIdentifier] || selfInfo[(__bridge NSString *)kSecCodeInfoTeamIdentifier] || geteuid()==0)REJECT(110);}

 NSArray *parents=m[@"parents"];if(![parents isKindOfClass:NSArray.class] || parents.count==0 || parents.count>8)REJECT(113);BOOL matched=NO;
 for(NSDictionary *pin in parents){
  if(![pin isKindOfClass:NSDictionary.class])REJECT(115);
  NSString *relative=pin[@"path"];
  if(![relative isKindOfClass:NSString.class] || [relative hasPrefix:@"/"] || [relative.pathComponents containsObject:@".."] || [relative.pathComponents containsObject:@"."])REJECT(114);
  BOOL closed=(same(relative,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent") || same(relative,@"Library/LaunchServices/NativeTUNHelper"));
  if(!closed)REJECT(115);
  NSString *path=[contents stringByAppendingPathComponent:relative];
  if(development) {
   if(!installationRoleFromManifest(verifiedManifest,workerRel,relative,pin))REJECT(116);
  } else {
   NSDictionary *parentCode=signing(path,NO);
   if(!codePolicy(parentCode,effectiveTeam,NO))REJECT(116);
  }
  if(same(path,p[@"path"]) && same(pin[@"sha256"],p[@"sha256"]) && same(pin[@"cdhash"],p[@"cdhash"]) && same(pin[@"identifier"],p[@"identifier"]))matched=YES;
 }
 if(!matched)REJECT(117);

 NSDictionary *principal=p;
 if(geteuid()==0){
  if(!development || [p[@"uid"] unsignedIntValue]!=0)REJECT(118);
  NSDictionary *maybeAgent=peer(4);
  if(!maybeAgent)REJECT(122);
  NSString *agent=[contents stringByAppendingPathComponent:@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"];
  NSDictionary *pin=m[@"originAgent"];
  if(![pin isKindOfClass:NSDictionary.class] || !installationRoleFromManifest(verifiedManifest,workerRel,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",pin) ||
     [maybeAgent[@"uid"] unsignedIntValue]==0 || !protectedPath(agent) ||
     !same(maybeAgent[@"path"],agent) || !same(maybeAgent[@"sha256"],pin[@"sha256"]) ||
     !same(maybeAgent[@"cdhash"],pin[@"cdhash"]) || !same(maybeAgent[@"identifier"],pin[@"identifier"]))REJECT(119);
  principal=maybeAgent;
 } else if([p[@"uid"] unsignedIntValue]!=geteuid())REJECT(120);

 NSString *profilesPath=[contents stringByAppendingPathComponent:@"Resources/NativeWorkerProfiles.json"];
 NSString *profilesSHA=@"";
 if(access(profilesPath.fileSystemRepresentation,F_OK)==0) {
  profilesSHA=prehashed[profilesPath] ?: hashFile(profilesPath) ?: @"";
  if(m[@"profilesSHA256"] && !same(profilesSHA,m[@"profilesSHA256"]))REJECT(121);
 }
 NSArray *bindings=[m[@"bindings"] isKindOfClass:NSArray.class]?m[@"bindings"]:@[];
 if(![boundedData(manifestPath,262144) isEqual:bytes] ||
    !sameStatIdentity(binary,&binaryStatBefore) ||
    !sameStatIdentity(manifestPath,&manifestStatBefore) ||
    !sameStatIdentity(p[@"path"],&peerStatBefore) ||
    (hasCodeResStat && !sameStatIdentity(codeResourcesPath,&codeResStatBefore)))REJECT(123);
 NSDictionary *result=@{
  @"parent":p,
  @"principal":principal,
  @"mode":mode,
  @"contents":contents,
  @"manifestSHA256":trustDataHash(bytes)?:@"",
  @"profilesSHA256":profilesSHA,
  @"bindings":bindings,
  @"noWireGrants":@YES
 };
 NSData *out=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil];
 if(!out || out.length>262144 || trustAuxiliaryCleanup())REJECT(124);
 char *value=malloc(out.length+1);if(!value){*error=ENOMEM;REJECT(125);}
 memcpy(value,out.bytes,out.length);value[out.length]=0;*error=0;return value;
 }
}
void tideway_parent_free(void *value){free(value);}
static char *brokerJSON(NSDictionary *object,int *error) {
 if(!object || trustAuxiliaryCleanup()){*error=EPERM;return NULL;}NSData *d=[NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys error:nil];if(!d || d.length>262144){*error=EINVAL;return NULL;}char *r=malloc(d.length+1);if(!r){*error=ENOMEM;return NULL;}memcpy(r,d.bytes,d.length);r[d.length]=0;*error=0;return r;
}
char *tideway_broker_self(int *error) {
 @autoreleasepool {audit_token_t t={{0}};mach_msg_type_number_t n=TASK_AUDIT_TOKEN_COUNT;if(task_info(mach_task_self(),TASK_AUDIT_TOKEN,(task_info_t)&t,&n)!=KERN_SUCCESS || n!=TASK_AUDIT_TOKEN_COUNT){*error=EPERM;return NULL;}return brokerJSON(actor(t),error);}
}
char *tideway_broker_resource(int fd,int *error) {
 @autoreleasepool {
 struct stat a={0},b={0};if(fstat(fd,&a)){*error=errno;return NULL;}
 NSMutableDictionary *r=[@{@"device":@((uint64_t)a.st_dev),@"inode":@((uint64_t)a.st_ino),@"mode":@((uint32_t)(a.st_mode&S_IFMT))} mutableCopy];
 if(S_ISSOCK(a.st_mode)) {
  struct socket_fdinfo x={0},y={0};if(proc_pidfdinfo(getpid(),fd,PROC_PIDFDSOCKETINFO,&x,sizeof(x))!=sizeof(x) || !x.psi.soi_so || proc_pidfdinfo(getpid(),fd,PROC_PIDFDSOCKETINFO,&y,sizeof(y))!=sizeof(y) || x.psi.soi_so!=y.psi.soi_so || x.psi.soi_family!=y.psi.soi_family || x.psi.soi_type!=y.psi.soi_type){*error=ESTALE;return NULL;}
  r[@"object"]=@(x.psi.soi_so);r[@"socketKind"]=@(x.psi.soi_kind);r[@"family"]=@(x.psi.soi_family);r[@"socketType"]=@(x.psi.soi_type);
  if(x.psi.soi_kind==SOCKINFO_KERN_CTL){struct kern_ctl_info *k=&x.psi.soi_proto.pri_kern_ctl;if(memcmp(k,&y.psi.soi_proto.pri_kern_ctl,sizeof(*k))){*error=ESTALE;return NULL;}r[@"controlID"]=@(k->kcsi_id);r[@"unit"]=@(k->kcsi_unit);r[@"controlName"]=@(k->kcsi_name);}
 } else if(S_ISFIFO(a.st_mode)) {
  struct pipe_fdinfo x={0},y={0};if(proc_pidfdinfo(getpid(),fd,PROC_PIDFDPIPEINFO,&x,sizeof(x))!=sizeof(x) || !x.pipeinfo.pipe_handle || proc_pidfdinfo(getpid(),fd,PROC_PIDFDPIPEINFO,&y,sizeof(y))!=sizeof(y) || x.pipeinfo.pipe_handle!=y.pipeinfo.pipe_handle){*error=ESTALE;return NULL;}r[@"object"]=@(x.pipeinfo.pipe_handle);
 } else { *error=ENOTSUP;return NULL; }
 if(fstat(fd,&b) || a.st_dev!=b.st_dev || a.st_ino!=b.st_ino || a.st_mode!=b.st_mode){*error=ESTALE;return NULL;}return brokerJSON(r,error);
 }
}

int tideway_broker_verify_utun_fast(
    int fd,
    uint64_t expected_dev,
    uint64_t expected_ino,
    uint32_t expected_mode,
    uint64_t expected_object,
    uint32_t expected_control_id,
    uint32_t expected_unit
) {
 struct stat st = {0};
 if (fstat(fd, &st) != 0) {
  return errno ? errno : EBADF;
 }
 if ((uint64_t)st.st_dev != expected_dev ||
     (uint64_t)st.st_ino != expected_ino ||
     (uint32_t)(st.st_mode & S_IFMT) != expected_mode ||
     !S_ISSOCK(st.st_mode)) {
  return ESTALE;
 }
 struct socket_fdinfo info = {0};
 if (proc_pidfdinfo(getpid(), fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != (int)sizeof(info)) {
  return errno ? errno : ESTALE;
 }
 if (!info.psi.soi_so ||
     info.psi.soi_so != expected_object ||
     info.psi.soi_kind != SOCKINFO_KERN_CTL) {
  return ESTALE;
 }
 struct kern_ctl_info *k = &info.psi.soi_proto.pri_kern_ctl;
 if (k->kcsi_id != expected_control_id ||
     k->kcsi_unit != expected_unit ||
     strncmp(k->kcsi_name, "com.apple.net.utun_control", sizeof(k->kcsi_name)) != 0) {
  return ESTALE;
 }
 return 0;
}

int tideway_parent_peer_matches(
    int fd,
    int expected_pid,
    uint32_t expected_uid,
    uint32_t expected_exec_version,
    uint64_t expected_start_sec,
    uint64_t expected_start_usec,
    const char *expected_boot_id,
    int require_ppid
) {
 if (fd < 0 || expected_pid <= 0 || !expected_boot_id || !expected_boot_id[0]) {
  return EINVAL;
 }
 if (require_ppid && getppid() != expected_pid) {
  return EPERM;
 }
 audit_token_t channel = {{0}};
 socklen_t length = sizeof(channel);
 pid_t pid = 0;
 socklen_t pl = sizeof(pid);
 if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &channel, &length) != 0 ||
     length != sizeof(channel) ||
     getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pl) != 0 ||
     pid != expected_pid ||
     audit_token_to_pid(channel) != pid ||
     audit_token_to_euid(channel) != expected_uid ||
     audit_token_to_pidversion(channel) != expected_exec_version) {
  return ESTALE;
 }
 task_name_t task = MACH_PORT_NULL;
 if (task_name_for_pid(mach_task_self(), pid, &task) != KERN_SUCCESS) {
  return ESTALE;
 }
 audit_token_t live = {{0}};
 mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
 int ok = (task_info(task, TASK_AUDIT_TOKEN, (task_info_t)&live, &count) == KERN_SUCCESS &&
           count == TASK_AUDIT_TOKEN_COUNT &&
           memcmp(&live, &channel, sizeof(live)) == 0);
 mach_port_deallocate(mach_task_self(), task);
 if (!ok) {
  return ESTALE;
 }
 struct proc_bsdinfo bsd = {0};
 if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != (int)sizeof(bsd) ||
     bsd.pbi_pid != (uint32_t)pid ||
     bsd.pbi_uid != expected_uid ||
     (uint64_t)bsd.pbi_start_tvsec != expected_start_sec ||
     (uint64_t)bsd.pbi_start_tvusec != expected_start_usec) {
  return ESTALE;
 }
 char boot[64] = {0};
 size_t bootLength = sizeof(boot);
 if (sysctlbyname("kern.bootsessionuuid", boot, &bootLength, NULL, 0) != 0 || !boot[0]) {
  return ESTALE;
 }
 if (strcasecmp(boot, expected_boot_id) != 0) {
  return ESTALE;
 }
 return 0;
}
