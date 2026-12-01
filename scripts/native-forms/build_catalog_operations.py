"""Prepare inert per-ID inputs from accepted metadata, never configuration files.

This is a native control input plan, not GUI or schema acceptance evidence.
Every occurrence, shape prohibition, source gap and schema identity is retained.
"""
from pathlib import Path
import hashlib
import json
import sys
from fractions import Fraction

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / 'scripts/catalog/runtime_v2'))
from exact import loads, ExactNumber


def number(value):
    return Fraction(value.lexeme if isinstance(value, ExactNumber) else str(value))


def main():
    expectation_path = ROOT / 'docs/evidence/v3-s2-form-expectations-1/expectations.json'
    schema_path = ROOT / 'Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2/schema.json'
    reference_path = ROOT / 'docs/evidence/v3-s2-reference-review-1/review.json'
    for path, sha in [(expectation_path, 'd5f80cb648e0abcf4a5e947be3217da1f4a5ec142c225a2ac59ef2d270d52ff2'),
                      (schema_path, '15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47'),
                      (reference_path, '6c2a072422fc728a1b32244184b23fb0e43d02a0871a0015b87b7f52a0d524ed')]:
        if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != sha:
            raise RuntimeError('fixed catalog operation input changed')
    expected = json.loads(expectation_path.read_bytes())
    references = json.loads(reference_path.read_bytes())
    schema = loads(schema_path.read_bytes())

    def resolve(pointer):
        value = schema
        if not pointer.startswith('#'):
            raise RuntimeError('nonlocal fixed schema reference')
        for segment in pointer[2:].split('/') if pointer != '#' else []:
            key = segment.replace('~1', '/').replace('~0', '~')
            value = value[int(key)] if isinstance(value, list) else value[key]
        return value

    def nodes(context, include_alternatives=False):
        pending = [loads(context['constraints_native_json'])]
        if context['schema_pointer']:
            pending.append(resolve(context['schema_pointer']))
        seen = set()
        result = []
        while pending:
            value = pending.pop()
            result.append(value)
            if not isinstance(value, dict):
                continue
            ref = value.get('$ref')
            if ref and ref not in seen:
                seen.add(ref)
                pending.append(resolve(ref))
            pending += value.get('allOf', [])
            if include_alternatives:
                pending += value.get('oneOf', []) + value.get('anyOf', [])
        return result

    def scalar(value):
        if isinstance(value, ExactNumber):
            return {'kind': 'number', 'text': value.lexeme}
        if value is None:
            return {'kind': 'null', 'text': ''}
        if isinstance(value, bool):
            return {'kind': 'bool', 'text': 'true' if value else 'false'}
        if isinstance(value, str):
            return {'kind': 'string', 'text': value}
        return {'kind': 'array' if isinstance(value, list) else 'object', 'text': '',
                'containerInput': 'empty native container; nested content is edited through child controls'}

    recipes = []
    for id, context in expected['contexts'].items():
        local = nodes(context)
        possible = nodes(context, True)
        choices = next(([v['const']] for v in local if isinstance(v, dict) and 'const' in v), None)
        if choices is None:
            choices = next((v[key] for v in local if isinstance(v, dict) for key in ['enum', 'declared_enum'] if key in v and v[key]), None)
        types = set()
        for value in possible:
            if not isinstance(value, dict):
                continue
            declared = value.get('type', [])
            types.update([declared] if isinstance(declared, str) else declared)
            if 'const' in value:
                types.add(scalar(value['const'])['kind'])
        types = {('number' if type == 'integer' else 'bool' if type == 'boolean' else type) for type in types}
        allowed = [kind for kind in ['string', 'number', 'bool', 'object', 'array', 'null'] if kind in types]
        if choices:
            create, modify = scalar(choices[0]), scalar(choices[-1])
        else:
            kind = allowed[0] if allowed else 'string'
            if kind == 'number':
                minimum = max([number(value[key]) + (1 if key == 'exclusiveMinimum' else 0)
                               for value in local if isinstance(value, dict) for key in ['minimum', 'exclusiveMinimum'] if key in value] + [Fraction(0)])
                maximum = min([number(value[key]) - (1 if key == 'exclusiveMaximum' else 0)
                               for value in local if isinstance(value, dict) for key in ['maximum', 'exclusiveMaximum'] if key in value] + [minimum + 1])
                first = minimum.numerator // minimum.denominator + (minimum.denominator != 1)
                second = first + 1 if first + 1 <= maximum else first
                create, modify = {'kind': kind, 'text': str(first)}, {'kind': kind, 'text': str(second)}
            elif kind == 'bool':
                create, modify = {'kind': kind, 'text': 'false'}, {'kind': kind, 'text': 'true'}
            elif kind == 'string':
                strings = ['NON_SECRET_TEST_VALUE', 'NON_SECRET_TEST_VALUE_CHANGED']
                refs = context['ref_chain'] + [value.get('$ref', '') for value in possible if isinstance(value, dict)]
                if any('Duration' in ref for ref in refs):
                    strings = ['1s', '2.500s']
                if any('Address' in ref or 'IPPrefix' in ref for ref in refs):
                    strings = ['192.0.2.1', '192.0.2.2']
                sensitivity = expected['fields'].get(id, {}).get('sensitivity', {})
                if sensitivity.get('classification') == 'key_material' or sensitivity.get('leaf_secret'):
                    strings = ['NON_SECRET_NOT_A_PRIVATE_KEY', 'NON_SECRET_NOT_A_PRIVATE_KEY_CHANGED']
                create, modify = {'kind': kind, 'text': strings[0]}, {'kind': kind, 'text': strings[1]}
            else:
                create = modify = {'kind': kind, 'text': '', 'containerInput': 'native structured child operations required for a nonempty modification'}
        reference = references['occurrence_reviews'].get(id)
        field = expected['fields'].get(id, {})
        recipes.append({'id': id, 'kind': context['kind'], 'parent': context['parent'], 'pattern': context['pattern'],
                        'schemaPointer': context['schema_pointer'], 'contexts': context['branch_conditions'], 'refChain': context['ref_chain'],
                        'createInput': create, 'modifyInput': modify, 'knownShapeKinds': allowed,
                        'knownForbiddenSchema': any(value is False or isinstance(value, dict) and value.get('boolean_schema') is False for value in local),
                        'sourceFieldIDs': field.get('source_field_ids', []), 'sourceEffect': field.get('source_effect'),
                        'macClassification': field.get('mac_classification'),
                        'referenceNamespaces': reference['expected_GUI_namespaces'] if reference else [],
                        'operationScope': 'fixed explicit nonsecret scalar/control inputs; known constraints, drafts, containers and references must be observed in the actual native driver; schema/runtime completion not inferred'})
    if len(recipes) != 17957 or len({row['id'] for row in recipes}) != 17957 or len({row['schemaPointer'] for row in recipes if row['schemaPointer']}) != 4790:
        raise RuntimeError('complete catalog/schema identity set changed')
    value = {'version': 'forms-full-catalog-control-input-plan-1', 'contractSHA': '63f5d0a2143a038005a4475e0eba337cad274d6d72eada6b622f7c3bf183a981',
             'expectationsSHA': hashlib.sha256(expectation_path.read_bytes()).hexdigest(), 'schemaSHA': hashlib.sha256(schema_path.read_bytes()).hexdigest(),
             'occurrenceCount': 17957, 'fieldCount': 9506, 'schemaNodeCount': 4790,
             'recipes': recipes, 'scope': 'input plan only; no GUI actions, saves, source resources, core or system network operation; all per-ID acceptance pending actual evidence'}
    path = ROOT / 'docs/evidence/v3-s2-forms-1/catalog-operations.json'
    raw = (json.dumps(value, ensure_ascii=True, separators=(',', ':')) + '\n').encode()
    with path.open('xb') as out:
        out.write(raw)
    if path.read_bytes() != raw:
        raise RuntimeError('catalog plan readback failed')
    print(json.dumps({'path': str(path.relative_to(ROOT)), 'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest(),
                      'occurrenceCount': len(recipes), 'nativeGUIAcceptance': 'pending'}))


if __name__ == '__main__':
    main()
