#!/usr/bin/env python3
"""Read only fixed metadata using the accepted CatalogV2, never resource assets."""
import hashlib,json,sys
from pathlib import Path
R=Path(__file__).resolve().parents[2];B=R/'.build/v3-s2-validation-1';E=R/'docs/evidence/v3-s2-validation-1'
sys.dont_write_bytecode=True
sys.path.insert(0,str(R/'scripts/catalog/runtime_v2'))
from reader_v2 import CatalogV2
from wire_v2 import tagged

def main():
 b=B/'inputs';b.mkdir(parents=True,exist_ok=True)
 c=CatalogV2(R/'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2',expected_contract_sha256='63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981')
 sample=c.occurrence_view(c.index_view()['current_source_unknown7_IDs'][0])
 (E/'catalog-shape-sample.json').write_text(json.dumps(tagged(sample),ensure_ascii=False,indent=2)+'\n')
 facts=[]
 for id in c._legacy.of_kind('field')+c._legacy.of_kind('source_omitted_field'):
  v=c.occurrence_view(id);old=c.legacy_occurrence_snapshot(id);base=old['base'];effective=old['effective'];s=v['source_effect'];sens=effective['sensitivity']
  facts.append({'id':id,'pattern':base['json_pointer_pattern'],'branches':[{'at':x['at'],'type':x.get('discriminators',{}).get('type','')}for x in base.get('type_branches',[])],
   'sourceStatus':s['status'],'schemaCovered':bool(base.get('schema_pointer'))and base['kind']!='source_omitted_field','operatingSystems':[], 'buildTags':[],
   'needsUser':bool(sens.get('leaf_secret',False))or sens.get('classification')in ['credential','key_material','file_path','certificate_material'],'evidenceRefs':s['ordered_evidence_refs']})
 factories=[]
 for id in c.factories():
  f=c._legacy.factory(id);factories.append({'id':id,'category':f['category'],'type':f['type'],'status':f['registry_status'],'root':f['root_pattern']})
 p={'version':'native-validation-catalog-projection-v1','catalogManifestSHA256':'f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d','outerContractSHA256':'63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981','schemaSHA256':'15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47', 'facts':facts,'factories':factories,'preservedOccurrenceCount':17957,'preservedFieldCount':len(facts),'sourceUnknownCount':7}
 raw=json.dumps(p,ensure_ascii=True,separators=(',',':')).encode()+b'\n';(b/'catalog-projection.json').write_bytes(raw)
 schema=(R/'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json').read_bytes();(b/'schema.json').write_bytes(schema)
 (E/'catalog-projection-receipt.json').write_text(json.dumps({'projection_sha256':hashlib.sha256(raw).hexdigest(),'bytes':len(raw),'facts':len(facts),'factories':len(factories),'producer':'accepted CatalogV2 occurrence_view / legacy_occurrence_snapshot / factory view','schema_sha256':hashlib.sha256(schema).hexdigest(),'metadata_only':True,'no_user_resources':True},indent=2)+'\n')
 print(json.dumps({'facts':len(facts),'factories':len(factories),'bytes':len(raw),'sample':str(E/'catalog-shape-sample.json')}))
if __name__=='__main__':main()
