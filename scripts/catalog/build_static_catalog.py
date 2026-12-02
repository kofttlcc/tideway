#!/usr/bin/env python3
"""Offline build-time static catalog generator (SOP Step B1.1).

Reads s2-catalog-2 metadata, JSON Schema, and static form policies offline,
then generates deterministic static catalog resources with zero hardcoded
element-count locks and zero machine-local paths into both:
  - Resources/Catalog/
  - Sources/TidewayNativeUI/Resources/Catalog/
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys
import zlib


REPO_ROOT = Path(__file__).resolve().parents[2]
RUNTIME_V2_DIR = Path(__file__).resolve().parent / "runtime_v2"
DEFAULT_BUNDLE = REPO_ROOT / "Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2"
DEFAULT_SHAPE_POLICY = REPO_ROOT / "docs/evidence/v3-s2-forms-1/source-shape-policy.json"
DEFAULT_REFERENCE_POLICY = REPO_ROOT / "scripts/native-forms/reference-location-policy.json"
DEFAULT_RESOURCE_POLICY = REPO_ROOT / "scripts/native-forms/resource-location-policy.json"
DEFAULT_OUTPUT_DIRS = [
    REPO_ROOT / "Resources/Catalog",
    REPO_ROOT / "Sources/TidewayNativeUI/Resources/Catalog",
]


def load_runtime_v2():
    """Import runtime_v2 helpers without mutating repo artifacts."""
    sys.path.insert(0, str(RUNTIME_V2_DIR))
    import reader_v2  # type: ignore
    import wire_v2  # type: ignore
    return reader_v2, wire_v2


def infer_core_version(bundle_dir: Path, explicit: str | None) -> str:
    """Derive sing-box version dynamically from explicit flag or bundle ancestor path."""
    if explicit:
        return explicit.lstrip("v")
    for part in reversed(bundle_dir.parts):
        match = re.match(r"^sing-box-(.+)$", part)
        if match:
            return match.group(1)
    return "0.0.0"


def compute_contract_sha(bundle_dir: Path) -> str:
    """Compute contract digest dynamically from bundle contract metadata."""
    for name in ("contract-v2.json", "contract.json"):
        candidate = bundle_dir / name
        if candidate.is_file():
            return hashlib.sha256(candidate.read_bytes()).hexdigest()
    raise FileNotFoundError(f"No contract file found under {bundle_dir}")


def raw_json_fallback(value):
    """Serialize ExactNumber or fallback values into plain JSON without loss of integer precision."""
    if hasattr(value, "lexeme"):
        lexeme = value.lexeme
        if "." not in lexeme and "e" not in lexeme.lower():
            return int(lexeme)
        return float(lexeme)
    raise TypeError(f"Unsupported value type for raw JSON: {type(value).__name__}")


def match_resource_location(resource_policy: dict, pattern: str, branches: list[dict], constraints: dict, known_kinds: set[str], occurrence_id: str) -> dict | None:
    """Match an occurrence against static resource-location classification rules."""
    if constraints.get("boolean_schema") is False:
        return None
    base = pattern
    while base.endswith("/*") or base.endswith("/{key}"):
        base = base.rsplit("/", 1)[0]

    def has_branch(requirement: dict) -> bool:
        return any(
            b["at"] == requirement["at"]
            and b.get("discriminators", {}).get("type") in requirement["types"]
            for b in branches
        )

    for rule in resource_policy.get("rules", []):
        selector = rule["selector"]
        if "paths" in selector and base not in selector["paths"]:
            continue
        if "suffix" in selector and not base.endswith(selector["suffix"]):
            continue
        if "suffixes" in selector and not any(base.endswith(s) for s in selector["suffixes"]):
            continue
        if known_kinds and "allowedKinds" in selector and not known_kinds.intersection(selector["allowedKinds"]):
            continue
        if not all(has_branch(req) for req in selector.get("branchRequirements", [])):
            continue
        if "ownerScopes" in selector and not any(
            scope["path"] == base and all(has_branch(req) for req in scope["branchRequirements"])
            for scope in selector["ownerScopes"]
        ):
            continue
        if any(base.startswith(prefix) for prefix in selector.get("excludePrefixes", [])):
            continue
        if "branchAt" in selector:
            at = base.rsplit("/", 1)[0] if selector["branchAt"] == "@parent" else selector["branchAt"]
            if not any(b["at"] == at and b.get("discriminators", {}).get("type") in selector["types"] for b in branches):
                continue

        unknown = occurrence_id in rule.get("sourceUnknownOccurrenceIDs", [])
        explanation = rule["description"] + (" " + rule["sourceUnknownExplanation"] if unknown else "")
        return {
            "role": rule["role"],
            "ruleID": rule["id"],
            "explanation": explanation,
            "sourceVersion": resource_policy["sourceVersion"],
            "allowedKinds": selector.get("allowedKinds", ["string"]),
            "excludedValues": rule.get("excludedValues", []),
            "sourceStatus": "sourceSupportedInferenceOrUnknown" if unknown else rule.get("sourceStatus", "reviewedSourceRole"),
            "sourceUnknowns": [rule["sourceUnknownExplanation"]] if unknown else [],
            "sourceRefs": [
                f"{src['path']}:{src['startLine']}-{src['endLine']} SHA {src['sha256']}"
                for src in rule.get("sources", [])
            ],
        }

    key = base.rsplit("/", 1)[-1]
    if (key in ("path", "external_ui") or key.endswith(("_path", "_directory", "_file"))) and (
        not known_kinds or known_kinds.intersection({"string", "array"})
    ):
        return {
            "role": "unknown",
            "ruleID": "",
            "explanation": "此位置參數的資源類別尚未由固定來源確認；保留自由文字，不推定為檔案或目錄。",
            "sourceVersion": resource_policy.get("sourceVersion", ""),
            "sourceRefs": [],
        }
    return None


def build_bootstrap(cat, contract_sha: str, tagged) -> dict:
    """Build compact CatalogBootstrap structure."""
    legacy = cat._legacy
    rows = []
    for occ_id, (base, effective) in legacy.index["records"].items():
        def field(key, fallback=None):
            try:
                return legacy._field(base, key)
            except KeyError:
                return fallback

        branches = [
            {"at": b["at"], "type": b.get("discriminators", {}).get("type", "")}
            for b in field("type_branches", [])
        ]
        control = field("gui_contract", {}).get("control", "structured")
        constraints = field("constraints", {})
        sensitivity = legacy._field(effective, "sensitivity")
        schema_type = constraints.get("type", "")
        rows.append({
            "id": occ_id,
            "path": field("json_pointer_pattern", ""),
            "kind": field("kind", ""),
            "parent": field("parent", "") or "",
            "branches": branches,
            "control": control,
            "schemaPointer": field("schema_pointer", "") or "",
            "schemaType": schema_type if isinstance(schema_type, str) else "",
            "searchTerms": legacy.index["search_terms"][occ_id],
            "sensitivity": sensitivity.get("classification", "unknown_review"),
            "displayPolicy": sensitivity.get("display_policy", "unknown"),
            "resourceReadPolicy": sensitivity.get("resource_read_policy", "classification_only; no implicit resource IO"),
            "referenceKinds": legacy._field(effective, "effective_tag_reference_kinds"),
            "mask": bool(sensitivity.get("leaf_secret", False) or "mask" in sensitivity.get("display_policy", "")),
        })

    factories = []
    for fid in legacy.factories():
        f = legacy.factory(fid)
        factories.append({
            "id": fid,
            "category": f["category"],
            "type": f["type"],
            "status": f["registry_status"],
            "root": f["root_pattern"],
            "fields": f["field_occurrence_ids"],
            "branches": f["branch_roots"],
        })

    return {
        "rows": rows,
        "factories": factories,
        "children": legacy.index["children"],
        "schemaNodeCount": len(legacy.index["schema_nodes"]),
        "recursiveEdgeCount": len(legacy.index["recursive_edges"]),
        "loadSeconds": "0.0",
        "contractSHA": contract_sha,
        "reviewIndex": tagged(cat.index_view()),
        "recursiveEdges": list(legacy.index["recursive_edges"]),
        "schemaPointers": list(legacy.index["schema_nodes"]),
    }


def build_forms_bootstrap(cat, contract_sha: str, shape_policy: dict, reference_policy: dict, resource_policy: dict, tagged) -> dict:
    """Build NativeFormsCatalog structure."""
    legacy = cat._legacy
    specs = []
    resources = {}
    for occ_id, (base, effective) in legacy.index["records"].items():
        def field(key, fallback=None):
            try:
                return legacy._field(base, key)
            except KeyError:
                return fallback

        patch = cat._assembled[2].get(occ_id)
        source_status = patch["after"].get("source_effect_status", "reviewed_source_annotation") if patch else "no_additional_review"
        constraints = field("constraints", {})
        kinds: set[str] = set()
        seen_refs: set[str] = set()
        stack: list = [constraints]
        pointer = field("schema_pointer", "")
        if pointer:
            stack.append(legacy.schema_node(pointer))
        while stack:
            node = stack.pop()
            if not isinstance(node, dict):
                continue
            types = node.get("type", [])
            kinds.update([types] if isinstance(types, str) else types)
            ref = node.get("$ref")
            if ref and ref not in seen_refs:
                seen_refs.add(ref)
                stack.append(legacy.schema_node(ref))
            for keyword in ("oneOf", "anyOf", "allOf"):
                stack.extend(node.get(keyword, []))

        resource = match_resource_location(
            resource_policy,
            field("json_pointer_pattern", ""),
            field("type_branches", []),
            constraints,
            kinds,
            occ_id,
        )
        if resource is not None:
            resources[occ_id] = resource

        specs.append({
            "id": occ_id,
            "constraints": tagged(constraints),
            "contexts": [
                {
                    "at": b["at"],
                    "keyword": b.get("keyword", "source_context"),
                    "schemaPointer": b.get("schema_pointer", ""),
                    "index": str(getattr(b.get("index"), "lexeme", b.get("index", ""))),
                    "discriminators": tagged(b.get("discriminators", {})),
                }
                for b in field("type_branches", [])
            ],
            "required": field("schema_required", False) is True,
            "nullable": field("schema_nullable", False) is True,
            "defaults": tagged(field("defaults", None)),
            "refChain": field("ref_chain", []),
            "sourceTypes": field("source_type_context", []),
            "documentationIDs": field("documentation", []),
            "sourceStatus": source_status,
            "platformRequirements": tagged(field("platform_requirements", [])),
            "buildConditions": tagged(legacy._field(effective, "build")),
            "presence": tagged(legacy._field(effective, "presence")),
            "disposition": tagged(field("disposition", None)),
        })

    schemas = {pointer: tagged(legacy.schema_node(pointer)) for pointer in legacy.index["schema_nodes"]}
    return {
        "version": "s2-forms-specifications-1",
        "contractSHA": contract_sha,
        "specs": specs,
        "schemas": schemas,
        "recursiveEdges": {
            edge_id: tagged(legacy._decode(node))
            for edge_id, node in legacy.index["recursive_edges"].items()
        },
        "resourceLocations": resources,
        "sourceShapes": shape_policy.get("shapes", {}),
        "referenceLocations": reference_policy.get("references", {}),
    }


def build_validation_projection(cat, bundle_dir: Path, contract_sha: str, schema_sha: str) -> dict:
    """Build NativeValidationCatalogProjection payload from bundle occurrences and factories."""
    legacy = cat._legacy
    facts = []
    field_ids = legacy.of_kind("field") + legacy.of_kind("source_omitted_field")
    for occ_id in field_ids:
        view = cat.occurrence_view(occ_id)
        snapshot = cat.legacy_occurrence_snapshot(occ_id)
        base = snapshot["base"]
        sensitivity = snapshot["effective"]["sensitivity"]
        source = view["source_effect"]
        facts.append({
            "id": occ_id,
            "pattern": base["json_pointer_pattern"],
            "branches": [
                {"at": b["at"], "type": b.get("discriminators", {}).get("type", "")}
                for b in base.get("type_branches", [])
            ],
            "sourceStatus": source["status"],
            "schemaCovered": bool(base.get("schema_pointer")) and base["kind"] != "source_omitted_field",
            "operatingSystems": [],
            "buildTags": [],
            "needsUser": bool(sensitivity.get("leaf_secret", False))
            or sensitivity.get("classification") in ("credential", "key_material", "file_path", "certificate_material"),
            "evidenceRefs": source["ordered_evidence_refs"],
        })

    factories = []
    for fid in cat.factories():
        f = legacy.factory(fid)
        factories.append({
            "id": fid,
            "category": f["category"],
            "type": f["type"],
            "status": f["registry_status"],
            "root": f["root_pattern"],
        })

    index_sha = hashlib.sha256((bundle_dir / "index.json").read_bytes()).hexdigest()
    unknown_count = sum(1 for fact in facts if fact["sourceStatus"] in ("unknown", "unreviewed"))
    return {
        "version": "native-validation-catalog-projection-v1",
        "catalogManifestSHA256": index_sha,
        "outerContractSHA256": contract_sha,
        "schemaSHA256": schema_sha,
        "facts": facts,
        "factories": factories,
        "preservedOccurrenceCount": len(legacy.index["records"]),
        "preservedFieldCount": len(facts),
        "sourceUnknownCount": unknown_count,
    }


def build_occurrences(cat, tagged) -> dict:
    """Build compact per-occurrence detail table for offline occurrence inspection."""
    occurrences = {}
    for occ_id in cat.index_view()["all_occurrence_IDs"]:
        ov = cat.occurrence_view(occ_id)
        se = ov.get("source_effect") or {}
        sr = ov.get("sensitivity_and_read_policy") or {}
        lm = ov.get("legacy_M_source") or {}
        entry = {
            "occurrence_id": ov["occurrence_id"],
            "kind": ov["kind"],
            "json_pointer_pattern": ov["json_pointer_pattern"],
            "status": se.get("status", "no_additional_review"),
            "state": se.get("state", "no_additional_review"),
        }
        if se.get("review_layer") is not None:
            entry["review_layer"] = se["review_layer"]
        if se.get("interpretation") is not None:
            entry["interpretation"] = se["interpretation"]
        if se.get("conditions"):
            entry["conditions"] = tagged(se["conditions"])
        if se.get("ordered_evidence_refs"):
            entry["ordered_evidence_refs"] = se["ordered_evidence_refs"]
        if se.get("gap") is not None:
            entry["gap"] = tagged(se["gap"])
        if sr.get("leaf_secret") is not None:
            entry["leaf_secret"] = sr["leaf_secret"]
        if sr.get("classification"):
            entry["classification"] = sr["classification"]
        if sr.get("resource_read_policy"):
            entry["resource_read_policy"] = sr["resource_read_policy"]
        if lm.get("value") is not None:
            entry["legacy_m_value"] = lm["value"]
        if lm.get("layer"):
            entry["legacy_m_layer"] = lm["layer"]
        occurrences[occ_id] = entry
    return occurrences


def build_branch_drafts(cat, tagged) -> dict:
    """Pre-expand normalized branch discriminator drafts for every branch occurrence."""
    legacy = cat._legacy
    drafts = {}
    for branch_id in legacy.of_kind("branch"):
        draft = legacy.branch_draft(branch_id)
        draft["native_discriminator_members"] = [
            [k, v] for k, v in draft.get("native_discriminator_members", [])
        ]
        drafts[branch_id] = tagged(draft)
    return drafts


def build_recursive_templates(cat, tagged) -> dict:
    """Pre-expand recursive template bindings and descendant occurrence IDs."""
    legacy = cat._legacy
    templates = {}
    for edge_id, encoded_edge in legacy.index["recursive_edges"].items():
        edge = legacy._decode(encoded_edge)
        sample_pointer = edge["at"].replace("*", "0")
        instance = legacy.recursive_instance(edge_id, sample_pointer)
        ref = instance["template_edge"]["ref"]
        roots = [
            occ_id
            for occ_id in legacy.index["by_schema_pointer"].get(ref, [])
            if legacy.lookup(occ_id)["base"]["kind"] == "ref_target"
        ]
        if not roots:
            raise ValueError(f"Recursive template root absent for edge {edge_id} ({ref})")
        root_occ = roots[0]
        frontier = [root_occ]
        seen = set()
        occ_ids = []
        while frontier:
            current = frontier.pop(0)
            if current in seen:
                continue
            seen.add(current)
            occ_ids.append(current)
            frontier.extend(cat.children(current))
        templates[edge_id] = tagged({
            "template_edge": instance["template_edge"],
            "template_schema": instance["template_schema"],
            "source_only_template_occurrences": instance["source_only_template_occurrences"],
            "expansion": instance.get("expansion"),
            "runtime": instance.get("runtime"),
            "template_root_occurrence_id": root_occ,
            "template_root_pattern": legacy.lookup(root_occ)["base"]["json_pointer_pattern"],
            "template_occurrence_ids": occ_ids,
        })
    return templates


def build_required_rules(cat, tagged) -> dict:
    """Pre-expand per-factory required evaluation rules and tagged raw facts."""
    rules = {}
    for fid in cat.factories():
        snap = cat.factory_view(fid)["legacy_factory_snapshot"]
        facts = snap.get("schema_required_facts", [])
        rules[fid] = {
            "registry_id": snap["registry_id"],
            "category": snap["category"],
            "type": snap["type"],
            "registry_status": snap["registry_status"],
            "root_pattern": snap["root_pattern"],
            "facts": [
                {
                    "occurrence_id": fact["occurrence_id"],
                    "schema_required": bool(fact.get("schema_required", True)),
                    "parent_pattern": fact["parent_pattern"],
                    "field_pattern": fact["field_pattern"],
                    "schema_pointer": fact.get("schema_pointer", ""),
                    "activation": fact.get("activation", ""),
                    "branch_conditions": [
                        {
                            "at": cond["at"],
                            "schema_pointer": cond.get("schema_pointer", ""),
                            "keyword": cond.get("keyword", ""),
                            "index": str(getattr(cond.get("index"), "lexeme", cond.get("index", ""))),
                            "discriminators": {
                                k: tagged(v) for k, v in (cond.get("discriminators") or {}).items()
                            },
                        }
                        for cond in fact.get("branch_conditions", [])
                    ],
                }
                for fact in facts
            ],
            "rawFacts": tagged(facts),
        }
    return rules


def assert_clean_outputs(payloads: dict[str, bytes]) -> None:
    """Verify generated artifacts contain zero machine-local paths or stale repository evidence links."""
    forbidden_fragments = (b"/Users/", b"/Volumes/", b"docs/evidence/")
    for name, raw in payloads.items():
        for fragment in forbidden_fragments:
            if fragment in raw:
                raise ValueError(f"Generated {name} contains forbidden path fragment: {fragment.decode()}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Generate offline static catalog files for TidewayNativeUI.")
    parser.add_argument("--bundle", type=Path, default=DEFAULT_BUNDLE, help="Path to s2-catalog-2 directory")
    parser.add_argument("--core-version", type=str, default=None, help="Override sing-box core version (e.g. 1.14.2)")
    parser.add_argument("--shape-policy", type=Path, default=DEFAULT_SHAPE_POLICY, help="Optional source-shape-policy.json path")
    parser.add_argument("--reference-policy", type=Path, default=DEFAULT_REFERENCE_POLICY, help="reference-location-policy.json path")
    parser.add_argument("--resource-policy", type=Path, default=DEFAULT_RESOURCE_POLICY, help="resource-location-policy.json path")
    parser.add_argument("--output-dir", type=Path, action="append", default=None, help="Output directory (repeatable)")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    bundle_dir = args.bundle.resolve()
    schema_path = bundle_dir / "schema.json"
    schema_bytes = schema_path.read_bytes()
    schema_obj = json.loads(schema_bytes)
    if not isinstance(schema_obj, dict) or schema_obj.get("$schema") != "https://json-schema.org/draft/2020-12/schema":
        raise ValueError("Invalid Draft 2020-12 schema.json input")

    core_version = infer_core_version(bundle_dir, args.core_version)
    contract_sha = compute_contract_sha(bundle_dir)
    schema_sha = hashlib.sha256(schema_bytes).hexdigest()

    shape_policy = json.loads(args.shape_policy.read_bytes()) if args.shape_policy and args.shape_policy.is_file() else {"shapes": {}}
    reference_policy = json.loads(args.reference_policy.read_bytes()) if args.reference_policy and args.reference_policy.is_file() else {"references": {}}
    resource_policy = json.loads(args.resource_policy.read_bytes()) if args.resource_policy and args.resource_policy.is_file() else {"rules": [], "sourceVersion": f"v{core_version}"}

    reader_v2, wire_v2 = load_runtime_v2()
    cat = reader_v2.CatalogV2(bundle_dir)
    tagged = wire_v2.tagged

    manifest = {
        "formatVersion": 1,
        "coreVersion": core_version,
        "coreTag": f"v{core_version}",
        "contractSHA": contract_sha,
        "schemaSHA256": schema_sha,
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }

    native_catalog = {
        "bootstrap": build_bootstrap(cat, contract_sha, tagged),
        "formsBootstrap": build_forms_bootstrap(cat, contract_sha, shape_policy, reference_policy, resource_policy, tagged),
        "validationProjection": build_validation_projection(cat, bundle_dir, contract_sha, schema_sha),
        "occurrences": build_occurrences(cat, tagged),
        "branchDrafts": build_branch_drafts(cat, tagged),
        "recursiveTemplates": build_recursive_templates(cat, tagged),
        "requiredRules": build_required_rules(cat, tagged),
    }

    native_catalog_json_bytes = json.dumps(
        native_catalog, ensure_ascii=False, default=raw_json_fallback, separators=(",", ":")
    ).encode("utf-8")
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")
    assert_clean_outputs({
        "sing-box.schema.json": schema_bytes,
        "catalog-manifest.json": manifest_bytes,
        "native-catalog.json": native_catalog_json_bytes,
    })

    # Raw deflate (RFC 1951) matches Apple Foundation NSData.decompressed(using: .zlib)
    # and keeps the ~92 MB catalog as a ~4.4 MB binary resource immune to accidental shell grep dumps.
    native_catalog_zlib_bytes = zlib.compress(native_catalog_json_bytes, level=6)[2:-4]
    payloads = {
        "sing-box.schema.json": schema_bytes,
        "catalog-manifest.json": manifest_bytes,
        "native-catalog.json.zlib": native_catalog_zlib_bytes,
    }

    output_dirs = [p.resolve() for p in (args.output_dir or DEFAULT_OUTPUT_DIRS)]
    for out_dir in output_dirs:
        out_dir.mkdir(parents=True, exist_ok=True)
        for filename, content in payloads.items():
            (out_dir / filename).write_bytes(content)
        print(f"Wrote static catalog artifacts to {out_dir}")

    for filename, content in payloads.items():
        print(f"  {filename}: {len(content)} bytes (sha256={hashlib.sha256(content).hexdigest()})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
