"""Rich private forms producer for the actual official 1.14.1 profile.

Reuses pure form rendering functions after supplying independent inputs. The
1.14.2 setup, policy pins and consumer overlays are never executed for 1.14.1.
"""
from pathlib import Path
import hashlib,base64,json,sys
ROOT=Path(__file__).resolve().parents[4];PROFILE=Path(__file__).parent
old_path=PROFILE/'catalog_bridge.py';prefix=old_path.read_text().split('for line in sys.stdin:\n',1)[0]
environment={'__file__':str(old_path),'__name__':'fixed141metadata'}
exec(compile(prefix,str(old_path),'exec'),environment)
catalog=environment['catalog'];tagged=environment['tagged'];old_handle=environment['handle'];profile=environment['profile']
shape_policy=json.loads((PROFILE/'source-shape-policy.json').read_bytes())
reference_policy=json.loads((PROFILE/'reference-location-policy.json').read_bytes())
resource_policy=json.loads((PROFILE/'resource-location-policy.json').read_bytes());validation_cache=None
if any(x['sourceVersion']!='v1.14.1' for x in [shape_policy,reference_policy,resource_policy]):raise RuntimeError('version-specific forms policies')
for id,hint in shape_policy['shapes'].items():
 if id not in catalog._legacy.index['records'] or not hint['sourceFieldIDs'] or not hint['sourceRefs']:raise RuntimeError('actual version shape binding')
# The form algorithm source is bundled and exactly pinned with this profile.
# Extract pure functions, not the old producer's frozen setup or stdin loop.
algorithm=(PROFILE/'forms-algorithms.py').read_text()
exec(compile(algorithm,str(PROFILE/'forms-algorithms.py'),'exec'),globals())
for line in sys.stdin:
 try:
  if '--fault-crash' in sys.argv:sys.exit(29)
  if '--fault-no-response' in sys.argv:environment['time'].sleep(300)
  request=json.loads(line)
  value=form_specs() if request['operation']=='forms-bootstrap' else (validation_inputs() if request['operation']=='validation-inputs' else (branch_draft(request) if request['operation']=='branch' else old_handle(request)))
  print(json.dumps({'ok':True,'response':value},ensure_ascii=True,separators=(',',':')),flush=True)
 except Exception as exc:print(json.dumps({'ok':False,'error':type(exc).__name__+': '+str(exc)},separators=(',',':')),flush=True)
