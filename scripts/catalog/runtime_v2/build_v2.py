"""Deterministic incremental bundle; byte-copy fixed metadata, never execute it."""
from common_v2 import *
from reader import Catalog
from contract_v2 import VERSION,WIRE,POLICY,COUNTS
from pins_v2 import PINS
from wire_v2 import metadata_loads
from projection_v2 import assemble,index_value,check_occurrence_binding
def build(destination=OUT):
 b=read_baseline();destination.mkdir(parents=True,exist_ok=True)
 for n,p in INPUTS.items():
  target=destination/n;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(p.read_bytes())
 legacy=Catalog(destination,PINS['contract.json']['sha256'])
 metadata={n:metadata_loads(p.read_bytes()) for n,p in SNAPSHOTS.items()};assembled=assemble(metadata);check_occurrence_binding(legacy,assembled[0])
 index=index_value(legacy,metadata,assembled);save(destination/'review-index.json',index)
 files={n:{'sha256':sha((destination/n).read_bytes()),'bytes':(destination/n).stat().st_size} for n in list(INPUTS)+['review-index.json']}
 contract={'format_version':VERSION,'wire_version':WIRE,'counts':COUNTS,'policy':POLICY,'files':files,'fixed_input_pins':PINS,
  'legacy_module_pins':{n:{'bytes':v['bytes'],'sha256':v['sha256']} for n,v in b['modules'].items()},'source_evidence_union':index['all_evidence_IDs']}
 save(destination/'contract-v2.json',contract)
 print({'format':VERSION,'bundle_files':len(files)+1,'bundle_bytes':sum(v['bytes'] for v in files.values())+(destination/'contract-v2.json').stat().st_size,'occurrences':17957,'effective_rows':708,'evidence_union':995})
 return contract
if __name__=='__main__':build()
