"""Exact public-source reference policies; never resolve or open their targets."""
from common import source

REVIEWED_REFERENCES={
 ('CCMServiceOptions','credential_path'):{
   'classification':'authentication_credential_reference','reference_target':'may_contain_OAuth_authentication_credentials',
   'resource_read_policy':'protected_authentication_asset; not an ordinary public asset; no implicit read authorization',
   'consumer_evidence':[source('service/ccm/service.go',173),source('service/ccm/service.go',205),source('service/ccm/service.go',275)],
   'doc_evidence':[source('docs/configuration/service/ccm.md',36),source('docs/configuration/service/ccm.md',44)],
   'source_behavior':'OAuth credential file; macOS source may read Keychain before file fallback and persists refreshed tokens; no such operations executed here'},
 ('OCMServiceOptions','credential_path'):{
   'classification':'authentication_credential_reference','reference_target':'may_contain_OAuth_authentication_credentials',
   'resource_read_policy':'protected_authentication_asset; not an ordinary public asset; no implicit read authorization',
   'consumer_evidence':[source('service/ocm/service.go',192),source('service/ocm/service.go',226),source('service/ocm/service.go',296)],
   'doc_evidence':[source('docs/configuration/service/ocm.md',36),source('docs/configuration/service/ocm.md',44)],
   'source_behavior':'OAuth credential file and refreshed-token persistence; default target not resolved or opened here'},
 ('DERPServiceOptions','config_path'):{
   'classification':'secret_material_reference','reference_target':'may_contain_private_key_material',
   'resource_read_policy':'protected_secret_asset; not an ordinary public asset; no implicit read authorization',
   'consumer_evidence':[source('service/derp/service.go',86),source('service/derp/service.go',140),source('service/derp/service.go',145),source('service/derp/service.go',448)],
   'doc_evidence':[source('docs/configuration/service/derp.md',41)],
   'source_behavior':'DERP configuration contains a NodePrivate PrivateKey consumed by the server; only public source inspected'},
 ('SSMAPIServiceOptions','cache_path'):{
   'classification':'authentication_credential_reference','reference_target':'may_contain_user_authentication_PSKs',
   'resource_read_policy':'protected_authentication_asset; not an ordinary public asset; no implicit read authorization',
   'consumer_evidence':[source('service/ssmapi/server.go',66),source('service/ssmapi/cache.go',171),source('service/ssmapi/cache.go',173)],
   'doc_evidence':[source('docs/configuration/service/ssm-api.md',51)],
   'source_behavior':'Cache serializes nonempty user passwords/PSKs with traffic and user state; cache target never opened here'}
}
