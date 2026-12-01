"""One-time integration from accepted source metadata, preserving old subjects."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[2]
REVIEW = ROOT / 'docs/evidence/v3-s2-resource-review-1/review.json'
POLICY = ROOT / 'scripts/native-forms/resource-location-policy.json'
SHA = '6fccaa9dbff781ac3bc363e47a69245d061f1a909f97318529221f51776d8d53'

def main():
    raw = REVIEW.read_bytes()
    if hashlib.sha256(raw).hexdigest() != SHA:
        raise RuntimeError('accepted resource review changed')
    before = POLICY.read_bytes()
    if hashlib.sha256(before).hexdigest() != '70b20b89be852b460cbcc931659f83e8bad50f9121a63a9c511847f6114ef6fa':
        raise RuntimeError('one-time integration requires recorded historical B policy')
    review = json.loads(raw)
    policy = json.loads(before)
    rules = {r['id']: r for r in policy['rules']}
    def anchors(ids):
        result = []
        for id in ids:
            a = review['source_anchors'][id]
            row = dict(a['local_pin'], startLine=a['start_line'], endLine=a['end_line'],
                       commit=a['commit'], sourceID=id, url=a['url'])
            if row not in result:
                result.append(row)
        return result
    def source_rule(id):
        return next(r for r in review['rules'] if r['rule_id'] == id)
    for id in ['dashboard-directory', 'certificate-data-directory']:
        rules[id]['sources'] += anchors(source_rule(id)['source_anchor_ids'])
        rules[id]['selector']['allowedKinds'] = ['string', 'array']
    rules['dashboard-directory']['description'] = 'API dashboard：只有字串分支或物件的 path 子欄位是目錄；布林只控制啟用，物件本身保持結構化表單。'
    scopes = {}
    owner_ids = source_rule('certificate-data-directory')['source_field_ids']
    owners = source_rule('certificate-data-directory')['source_owners']
    for row in review['occurrence_reviews'].values():
        if row['effective_rule_id'] != 'certificate-data-directory':
            continue
        branches = [{'at': b['at'], 'types': [b['discriminators']['type']]}
                    for b in row['branch_conditions'] if b.get('discriminators', {}).get('type')]
        key = json.dumps([row['pattern'], branches, row['source_field_ids']], sort_keys=True)
        scopes[key] = {'path': row['pattern'], 'branchRequirements': branches,
                       'sourceFieldIDs': row['source_field_ids'], 'reviewedOwners': owners}
    rules['certificate-data-directory']['selector'].pop('suffix')
    rules['certificate-data-directory']['selector']['ownerScopes'] = list(scopes.values())
    rules['certificate-data-directory']['description'] = '固定 ACME／Cloudflare Origin CA／舊 InboundACMEOptions 的資料目錄；依來源 owner、實際 type/context 與字串形狀限定，只記錄位置。'
    for omission in review['source_backed_omissions']:
        id = omission['finding_id']
        selector = {'paths': [omission['pattern']], 'allowedKinds': ['string', 'array']}
        if id == 'missing-hysteria-directory':
            selector['branchRequirements'] = [
                {'at': '/inbounds/*', 'types': ['hysteria2']},
                {'at': '/inbounds/*/masquerade', 'types': ['file']},
            ]
        description = {
            'missing-log-output': '紀錄輸出：空字串、stdout、stderr 選用 writer；其他字串才是可稍後建立的 append 輸出檔案。保留自由文字，不檢查 exists。',
            'missing-hysteria-directory': 'Hysteria2 的 file masquerade 目錄；同時限定入站 hysteria2 與 masquerade=file，不影響 URI／proxy 分支。',
            'missing-dhcp-files': 'Darwin DHCP lease 檔案清單；保留原生字串／陣列、分支與 item。僅記錄檔案位置，不讀取 lease 內容或宣稱平台驗證。',
        }[id]
        rule = {'id': id, 'role': omission['proposed_role'], 'selector': selector,
                'description': description, 'sourceStatus': 'sourceConfirmed',
                'sources': anchors(omission['source_anchor_ids'] + omission['source_declaration_anchor_ids'])}
        if id == 'missing-log-output':
            rule['excludedValues'] = ['', 'stdout', 'stderr']
        policy['rules'].insert(0, rule)
    limitations = {
        'http-outbound-request': '來源推論：原生 options.Path 已轉交 HTTP client；固定來源沒有下游格式化 body，不能由此宣稱完整 constructor／執行通過。',
        'service-usage-files': '來源未知：credential_path 已轉交平台讀寫函式，但固定來源缺少平台 body；leaf 的檔案／credential-store 用途尚未確認。',
        'openconnect-material-files': '來源推論：已見 Material.Path 及 dependency 讀檔；各 TLS／TNCC／token 原生欄位的直接 forwarding body 缺漏，constructor chain 未確認。',
        'openconnect-wrapper-files': '來源未知：已見 TNCC wrapper 執行來源；原生 forwarding 與 CSD／HIP consumers 缺漏。編輯時不執行 wrapper。',
        'openvpn-material-files': '來源推論：12 個 file 分類已確認在受審版存在，Material.Path 讀檔也有來源；各 client／server 欄位 adapter forwarding body 缺漏，完整 constructor chain 未確認。',
    }
    for unknown in review['source_unknowns']:
        r = rules[unknown['rule_id']]
        r['sourceUnknownOccurrenceIDs'] = unknown['affected_occurrence_ids']
        r['sourceUnknownExplanation'] = limitations[r['id']]
    policy['acceptedSourceReview'] = {'sha256': SHA, 'path': str(REVIEW.relative_to(ROOT)),
        'subjectPolicySHA': hashlib.sha256(before).hexdigest(),
        'dependencyReceipt': 'docs/evidence/v3-s2-forms-1/accepted-resource-review-dependency.json',
        'scope': 'RR01-RR04 source metadata; product/native verification remains separate'}
    updated = (json.dumps(policy, ensure_ascii=False, indent=2) + '\n').encode()
    POLICY.write_bytes(updated)
    if POLICY.read_bytes() != updated:
        raise RuntimeError('integrated policy readback failed')
    print(json.dumps({'policyBytes': len(updated), 'sha256': hashlib.sha256(updated).hexdigest(),
                      'rules': len(policy['rules']), 'certificateOwnerScopes': len(scopes),
                      'unknownContexts': sum(len(r.get('sourceUnknownOccurrenceIDs', [])) for r in policy['rules'])}))

if __name__ == '__main__':
    main()
