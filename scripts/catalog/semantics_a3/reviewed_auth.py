"""Parent-checked child source findings: auth labels, tokens and local gates."""
def auth_rules(add):
 def a(p,x,y,role,reason):return ('sing-box',p,x,y,role,reason)
 common=['fixed occurrence registration/build conditions inherited','constructor/check/runtime/GUI unverified; no real credentials or user assets read']
 for owner,proto,span,request in [('CCMUser','ccm',(174,205),(301,322)),('OCMUser','ocm',(193,226),(342,363))]:
  chain=[a('service/'+proto+'/service.go',*span,'typed_consumer','Typed users saved and user manager UpdateUsers called'),a('service/'+proto+'/service_user.go',14,28,'source_effect','Typed range tokenMap[Token]=Name, Authenticate exact map lookup'),a('service/'+proto+'/service.go',*request,'source_effect','Users-nonempty HTTP Bearer auth guard and unauthorized lookup result')]
  add([owner+'.Token'],chain,'Token is exact authentication map key, users-nonempty gate requires Bearer format and known token; duplicate Token last assignment wins. Source also logs unknown supplied token; this is source-only finding, no user token values read.',classification='conditional_local_auth_source',conditions=common)
  add([owner+'.Name'],chain,'Name is token map value returned as username and used for attribution; it is not token lookup key. Downstream WebSocket attribution is not verified.',classification='conditional_metadata_source',conditions=common)
 realm=[a('protocol/hysteria2/realm.go',45,62,'typed_consumer','Typed users require nonempty Name/Token; map copy of Name/MaxRealms'),a('protocol/hysteria2/realm_server.go',110,135,'source_effect','Bearer parser exact tokenMap lookup and context injection'),a('protocol/hysteria2/realm_server.go',275,312,'source_effect','Positive MaxRealms and name-keyed count enforce registration quota')]
 for field,meaning in {
  'Name':'Nonempty constructor gate and quota identity, session/log label; shared Name entries share counts. Not merely cosmetic metadata.',
  'Token':'Nonempty constructor gate; Bearer parser/exact token map lookup returns unauthorized for invalid token. Duplicate token last assignment wins.',
  'MaxRealms':'Only >0 activates quota; name count >= limit produces HTTP429. Zero/negative skips this particular limit guard; name-count lifecycle is a separate runtime concern.'}.items():
  add(['HysteriaRealmUser.'+field],realm,meaning,classification='conditional_local_auth_policy_source',conditions=common)
 # Exact indexed label reads do not prove dependency credential verification.
 for owner,p,ctor,callback in [
  ('HysteriaUser','protocol/hysteria/inbound.go',(87,104),(107,126)),
  ('Hysteria2User','protocol/hysteria2/inbound.go',(214,225),(228,249)),
  ('TUICUser','protocol/tuic/inbound.go',(88,111),(113,134)),
  ('TrojanUser','protocol/trojan/inbound.go',(46,51),(175,199)),
  ('VLESSUser','protocol/vless/inbound.go',(51,69),(158,182)),
  ('VMessUser','protocol/vmess/inbound.go',(51,81),(164,188)),
  ('SnellUser','protocol/snell/inbound.go',(41,56),(158,186)),
  ('ShadowsocksUser','protocol/shadowsocks/inbound_multi.go',(86,98),(155,181)),
  ('ShadowsocksDestination','protocol/shadowsocks/inbound_relay.go',(40,74),(117,137))]:
  add([owner+'.Name'],[a(p,*ctor,'typed_consumer','Typed users/destinations retained or indexed Name list built'),a(p,*callback,'source_effect','Selected context index chooses Name; nonempty sets metadata and log label')],
   'Name has conditional selected-user/destination metadata attribution in this exact owner; empty name uses no label or index logging. Dependency must supply matching authenticated context index; password/UUID/flow authentication and constructor success remain separately unknown.',classification='conditional_metadata_source',conditions=common+['matching dependency-authenticated context index; exact protocol/version branch retained'])
 add(['TrojanUser.Password'],[a('protocol/trojan/inbound.go',88,95,'typed_consumer','Typed callback Password array sent to local trojan UpdateUsers'),a('transport/trojan/service.go',43,75,'source_effect','Password-derived key map rejects duplicate users/password keys; incoming key lookup sets context or fallback'),a('transport/trojan/protocol.go',160,176,'dependency_effect','Fixed password-to-Key helper')],
  'Local Trojan service derives password header key, rejects duplicate key/user, matches incoming key or falls back, and sets user context. No material values operated here; no network auth test.',classification='conditional_local_auth_source',conditions=common)
