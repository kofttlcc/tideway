// Private closed installation policy. Included after bounded owner-backed
// file readers and codePolicy. Structural, ownership, ACL, code-signature,
// TeamIdentifier, and Designated Requirement checks are derived from the
// sealed installation directory rather than hardcoded release/SHA vectors.

static NSString *const TidewayProtectedVersionsRoot = @"/Library/Application Support/TidewayLocal/versions/";

static NSString *trustDataHash(NSData *data) {
 if(!data)return nil;
 unsigned char digest[CC_SHA256_DIGEST_LENGTH];
 CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
 NSMutableString *text=[NSMutableString string];
 for(NSUInteger i=0;i<sizeof(digest);i++)[text appendFormat:@"%02x",digest[i]];
 return text;
}
static BOOL trustKeys(id value,NSArray *keys) {
 return [value isKindOfClass:NSDictionary.class] && [[NSSet setWithArray:[value allKeys]] isEqualToSet:[NSSet setWithArray:keys]];
}
static BOOL trustHex(id value,NSUInteger count) {
 if(![value isKindOfClass:NSString.class] || [value length]!=count)return NO;
 return [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location==NSNotFound;
}
static BOOL trustInteger(id value,unsigned long long limit) {
 return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value)!=CFBooleanGetTypeID() &&
  [value doubleValue]>=0 && [value doubleValue]<=(double)limit && [value doubleValue]==(double)[value unsignedLongLongValue];
}
static BOOL trustRelative(id path) {
 if(![path isKindOfClass:NSString.class] || ![path length] || [path hasPrefix:@"/"] || [path rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0,1)]].location!=NSNotFound)return NO;
 for(NSString *part in [path componentsSeparatedByString:@"/"])if(!part.length || [part isEqual:@"."] || [part isEqual:@".."])return NO;
 return YES;
}
static BOOL validTeamIdentifier(NSString *team) {
 return [team isKindOfClass:NSString.class] && team.length==10 &&
  [team rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"] invertedSet]].location==NSNotFound;
}

typedef struct { const unsigned char *bytes; NSUInteger length,at,nodes; } trustJSONCursor;
static void trustJSONSpace(trustJSONCursor *c) { while(c->at<c->length && (c->bytes[c->at]==' ' || c->bytes[c->at]=='\n' || c->bytes[c->at]=='\r' || c->bytes[c->at]=='\t'))c->at++; }
static NSData *trustJSONString(trustJSONCursor *c) {
 if(c->at>=c->length || c->bytes[c->at]!='"')return nil;NSUInteger start=c->at++;
 while(c->at<c->length){unsigned char b=c->bytes[c->at++];if(b=='"')return [NSData dataWithBytes:c->bytes+start length:c->at-start];if(b<0x20)return nil;if(b=='\\'){if(c->at>=c->length)return nil;c->at++;}}
 return nil;
}
static BOOL trustJSONValue(trustJSONCursor *c,NSUInteger depth) {
 if(depth>64 || ++c->nodes>200000)return NO;trustJSONSpace(c);if(c->at>=c->length)return NO;
 unsigned char b=c->bytes[c->at];if(b=='"')return trustJSONString(c)!=nil;
 if(b=='{' || b=='['){BOOL object=b=='{';unsigned char end=object?'}':']';c->at++;trustJSONSpace(c);NSMutableSet *keys=[NSMutableSet set];
  if(c->at<c->length && c->bytes[c->at]==end){c->at++;return YES;}
  for(;;){if(object){trustJSONSpace(c);NSData *raw=trustJSONString(c);id key=raw?[NSJSONSerialization JSONObjectWithData:raw options:NSJSONReadingFragmentsAllowed error:nil]:nil;if(![key isKindOfClass:NSString.class] || [keys containsObject:key])return NO;[keys addObject:key];trustJSONSpace(c);if(c->at>=c->length || c->bytes[c->at++]!=':')return NO;}
   if(!trustJSONValue(c,depth+1))return NO;trustJSONSpace(c);if(c->at>=c->length)return NO;unsigned char next=c->bytes[c->at++];if(next==end)return YES;if(next!=',')return NO;
  }
 }
 NSUInteger start=c->at;while(c->at<c->length){b=c->bytes[c->at];if(b==',' || b=='}' || b==']' || b==' ' || b=='\n' || b=='\r' || b=='\t')break;c->at++;}return c->at>start;
}
static NSDictionary *trustJSON(NSData *data) {
 if(!data || !data.length || data.length>4*1024*1024)return nil;
 trustJSONCursor cursor={data.bytes,data.length,0,0};if(!trustJSONValue(&cursor,0))return nil;trustJSONSpace(&cursor);if(cursor.at!=cursor.length)return nil;
 id value=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];return [value isKindOfClass:NSDictionary.class]?value:nil;
}
static NSDictionary *trustProtectedJSON(NSString *path,NSUInteger limit) {
 return protectedPath(path)?trustJSON(boundedData(path,limit)):nil;
}
static BOOL trustFileRecordCached(
    NSString *version,
    NSString *relative,
    NSDictionary *record,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!trustRelative(relative) || !trustKeys(record,@[@"bytes",@"sha256",@"mode"]) || !trustHex(record[@"sha256"],64) || !trustInteger(record[@"bytes"],512*1024*1024) || !trustInteger(record[@"mode"],0777))return NO;
 NSString *path=[version stringByAppendingPathComponent:relative];struct stat st={0};
 if(!protectedPath(path) || lstat(path.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode) || st.st_size!=[record[@"bytes"] longLongValue] || (st.st_mode&0777)!=[record[@"mode"] unsignedIntValue])return NO;
 NSString *digest=prehashed[path];
 if(!digest) {
  digest=hashFile(path);
  if(!digest)return NO;
  if(prehashed)prehashed[path]=digest;
 }
 return same(digest,record[@"sha256"]);
}
static BOOL trustDevelopmentComponentCached(
    NSString *path,
    NSDictionary *component,
    NSString *team,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!trustKeys(component,@[@"path",@"identifier",@"sha256",@"cdhash"]) || !trustHex(component[@"sha256"],64) || !trustHex(component[@"cdhash"],40))return NO;
 NSString *identifier=component[@"identifier"];
 if(![identifier isKindOfClass:NSString.class] || !identifier.length || [identifier rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"] invertedSet]].location!=NSNotFound)return NO;
 NSString *digest=prehashed[path];
 if(!digest) {
  digest=hashFile(path);
  if(!digest)return NO;
  if(prehashed)prehashed[path]=digest;
 }
 if(!same(digest,component[@"sha256"]))return NO;
 NSString *text=[NSString stringWithFormat:@"anchor apple generic and certificate leaf[subject.OU] = \"%@\" and identifier \"%@\" and cdhash H\"%@\" and certificate leaf[subject.CN] = \"Apple Development:\"*",team,identifier,component[@"cdhash"]];
 SecRequirementRef requirement=NULL;SecStaticCodeRef code=NULL;CFDictionaryRef raw=NULL;NSDictionary *info=nil;
 BOOL ok=SecRequirementCreateWithString((__bridge CFStringRef)text,0,&requirement)==errSecSuccess &&
  SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path],0,&code)==errSecSuccess &&
  SecStaticCodeCheckValidity(code,kSecCSStrictValidate,requirement)==errSecSuccess &&
  SecCodeCopySigningInformation(code,kSecCSSigningInformation,&raw)==errSecSuccess;
 if(ok) {
  info=CFBridgingRelease(raw);
  ok=codePolicy(info,team,YES) && same(info[(__bridge NSString *)kSecCodeInfoIdentifier],identifier) && same(cdhash(info),component[@"cdhash"]);
 }
 if(code)CFRelease(code);if(requirement)CFRelease(requirement);return ok;
}
static BOOL isProtectedAppContents(NSString *contents) {
 if(![contents hasPrefix:TidewayProtectedVersionsRoot] || ![contents hasSuffix:@"/Tideway.app/Contents"])return NO;
 NSString *rest=[contents substringFromIndex:TidewayProtectedVersionsRoot.length];
 NSArray *parts=[rest pathComponents];
 return parts.count==3 && trustRelative(parts[0]) && [parts[1] isEqualToString:@"Tideway.app"] && [parts[2] isEqualToString:@"Contents"];
}
static NSDictionary *trustInstallationCached(
    NSString *contents,
    NSString *team,
    NSString *workerRelative,
    NSMutableDictionary<NSString *, NSString *> *prehashed
) {
 if(!isProtectedAppContents(contents) || !validTeamIdentifier(team))return nil;
 NSString *version=contents.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
 NSDictionary *manifest=trustProtectedJSON([version stringByAppendingPathComponent:@"Installation.json"],4*1024*1024);
 if(!trustKeys(manifest,@[@"format",@"release",@"service",@"files",@"directories",@"components",@"daemonSHA256"]) ||
    !trustInteger(manifest[@"format"],2) || (![manifest[@"format"] isEqual:@1] && ![manifest[@"format"] isEqual:@2]) ||
    ![manifest[@"release"] isKindOfClass:NSString.class] || ![manifest[@"release"] isEqualToString:version.lastPathComponent] ||
    !same(manifest[@"service"],@"local.tideway.native.tunhelper") || !trustHex(manifest[@"daemonSHA256"],64))return nil;
 NSDictionary *files=manifest[@"files"],*directories=manifest[@"directories"],*components=manifest[@"components"];
 if(![files isKindOfClass:NSDictionary.class] || files.count==0 || files.count>=4000 || ![directories isKindOfClass:NSDictionary.class] || directories.count>=4000 || ![components isKindOfClass:NSDictionary.class])return nil;
 NSDictionary *runtime=trustProtectedJSON([contents stringByAppendingPathComponent:@"Resources/NativeRuntime.json"],262144);
 NSString *agent=runtime[@"serviceName"];
 if(![agent isKindOfClass:NSString.class] || ![agent hasPrefix:@"local.tideway.native.runtime."])return nil;
 NSMutableDictionary *layouts=[@{
  @"app":@[@"Tideway.app/Contents/MacOS/TidewayApp",@"local.tideway.app.native.development"],
  @"coreworker":@[[@"Tideway.app/Contents/" stringByAppendingString:workerRelative],@"local.tideway.native.coreworker"],
  @"agent":@[@"Tideway.app/Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",agent],
  @"helper":@[@"Tideway.app/Contents/Library/LaunchServices/NativeTUNHelper",@"local.tideway.native.tunhelper"]
 } mutableCopy];
 if([components objectForKey:@"core"]) {
  layouts[@"core"]=@[@"Tideway.app/Contents/Resources/native-sing-box",@"local.tideway.native.core"];
 }
 if(![[NSSet setWithArray:components.allKeys] isEqualToSet:[NSSet setWithArray:layouts.allKeys]])return nil;
 NSMutableSet<NSString *> *verifiedComponentPaths=[NSMutableSet setWithCapacity:layouts.count];
 for(NSString *role in layouts) {
  NSArray *layout=layouts[role];
  NSDictionary *item=components[role];
  if(!trustKeys(item,@[@"path",@"identifier",@"sha256",@"cdhash"]) ||
     !same(item[@"path"],layout[0]) || !same(item[@"identifier"],layout[1]) ||
     !trustFileRecordCached(version,item[@"path"],files[item[@"path"]],prehashed) ||
     !same(files[item[@"path"]][@"sha256"],item[@"sha256"]))return nil;
  if(!trustDevelopmentComponentCached([version stringByAppendingPathComponent:item[@"path"]],item,team,prehashed))return nil;
  [verifiedComponentPaths addObject:item[@"path"]];
 }
 if([manifest[@"format"] isEqual:@2]) {
  for(NSString *relative in files) {
   if([verifiedComponentPaths containsObject:relative])continue;
   if(!trustFileRecordCached(version,relative,files[relative],prehashed))return nil;
  }
  for(NSString *relative in directories){
   if(!trustRelative(relative) || !trustInteger(directories[relative],0777))return nil;
   NSString *path=[version stringByAppendingPathComponent:relative];struct stat st={0};
   if(!protectedPath(path) || lstat(path.fileSystemRepresentation,&st) || !S_ISDIR(st.st_mode) || (st.st_mode&0777)!=[directories[relative] unsignedIntValue])return nil;
  }
  NSDictionary *daemonRecord=files[@"Service/local.tideway.native.tunhelper.plist"];
  if(!same(daemonRecord[@"sha256"],manifest[@"daemonSHA256"]) ||
     !protectedPath(@"/Library/LaunchDaemons/local.tideway.native.tunhelper.plist") ||
     !same(hashFile(@"/Library/LaunchDaemons/local.tideway.native.tunhelper.plist"),manifest[@"daemonSHA256"]))return nil;
  NSDirectoryEnumerator *inventory=[[NSFileManager defaultManager] enumeratorAtPath:[version stringByAppendingPathComponent:@"Tideway.app"]];
  if(!inventory)return nil;
  for(NSString *relative in inventory){NSString *path=[@"Tideway.app/" stringByAppendingString:relative];if(!files[path] && !directories[path])return nil;}
 }
 if(trustAuxiliaryCleanup())return nil;
 return manifest;
}
static BOOL installationRoleFromManifest(NSDictionary *manifest,NSString *workerRelative,NSString *relative,NSDictionary *pin) {
 if(!manifest)return NO;
 NSString *role=nil;
 if(same(relative,@"MacOS/TidewayApp"))role=@"app";
 else if(same(relative,workerRelative))role=@"coreworker";
 else if(same(relative,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"))role=@"agent";
 else if(same(relative,@"Library/LaunchServices/NativeTUNHelper"))role=@"helper";
 else if(same(relative,@"Resources/native-sing-box"))role=@"core";
 if(!role)return NO;
 NSDictionary *component=manifest[@"components"][role];
 NSString *path=[@"Tideway.app/Contents/" stringByAppendingString:relative];
 return component && same(component[@"path"],path) && same(component[@"identifier"],pin[@"identifier"]) && same(component[@"sha256"],pin[@"sha256"]) && same(component[@"cdhash"],pin[@"cdhash"]);
}
