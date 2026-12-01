"""Install only exact accepted field IDs into the Forms private GUI policy."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[2]


def main():
    dependency = ROOT / 'docs/evidence/v3-s2-forms-1/accepted-reference-review-dependency.json'
    if hashlib.sha256(dependency.read_bytes()).hexdigest() != '5660794836be1c97d20b613f1571a605db23f71c6fd3fa6211ecb23a6012e627':
        raise RuntimeError('accepted B reference dependency changed')
    review_path = ROOT / 'docs/evidence/v3-s2-reference-review-1/review.json'
    if hashlib.sha256(review_path.read_bytes()).hexdigest() != '6c2a072422fc728a1b32244184b23fb0e43d02a0871a0015b87b7f52a0d524ed':
        raise RuntimeError('accepted NR review changed')
    review = json.loads(review_path.read_bytes())
    path = ROOT / 'scripts/native-forms/reference-location-policy.json'
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != '1772f2ed3e700c973b10d045a0401e3f212ea8b4f8da9a969566d39deb2de376':
        raise RuntimeError('unexpected policy before first NR integration')
    policy = json.loads(raw)
    added = []
    for contract in review['specific_typed_contracts']:
        anchor = contract['source_anchor']
        source = anchor['accepted_source_pin']
        for id in contract['all_bound_field_ids']:
            if id in policy['references']:
                existing = policy['references'][id]
                if (existing['namespace'], existing['collection'], existing['requiredType']) != (contract['namespace'], contract['collection'], contract['required_factory_type']):
                    raise RuntimeError('existing resolved reference contract changed')
                continue
            policy['references'][id] = {
                'namespace': contract['namespace'], 'collection': contract['collection'],
                'requiredType': contract['required_factory_type'],
                'explanation': '此欄位只引用 endpoints 中 type 為 '+contract['required_factory_type']+' 的唯一 tag；依固定來源契約限制 collection 與具體型別，核心執行未驗證。',
                'sources': [{key: source[key] for key in ['path', 'bytes', 'sha256']} |
                            {'startLine': anchor['start_line'], 'endLine': anchor['end_line']}],
                'acceptedContractID': contract['contract_id'],
                'acceptedSourceFieldIDs': contract['accepted_source_field_ids'],
                'acceptedExpectationsPointer': anchor['accepted_expectations_pointer'],
            }
            added.append(id)
    if len(added) != 20 or len(policy['references']) != 21:
        raise RuntimeError('specific typed field denominator changed')
    policy['acceptedReviewSHA256'] = '6c2a072422fc728a1b32244184b23fb0e43d02a0871a0015b87b7f52a0d524ed'
    output = (json.dumps(policy, indent=2, ensure_ascii=False) + '\n').encode()
    path.write_bytes(output)
    if path.read_bytes() != output:
        raise RuntimeError('Forms reference policy readback failed')
    print(json.dumps({'path': str(path.relative_to(ROOT)), 'bytes': len(output), 'sha256': hashlib.sha256(output).hexdigest(),
                      'exactTypedFieldIDsAdded': added, 'existingResolvedPolicyRetained': True}))


if __name__ == '__main__':
    main()
