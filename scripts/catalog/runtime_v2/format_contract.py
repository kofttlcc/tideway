"""Portable frozen format identities; no project paths or filesystem access."""
import hashlib

VERSION='s2-catalog-1.0.0'
CATALOG_SHA='6200204000d1f293314b59d1d7bbec4445f11ee15d700e0cefad589f08bc11b9'
A2_MANIFEST_SHA='ffaba5388b2856289c78cd9cff23ef436db89de64f61ee5cfcad279b57b67ab1'
S0_MANIFEST_SHA='4133178b5534c8941a5159b8035a606fab6b0f46a89aeaa2b3cb39d3c144528c'
SCHEMA_SHA='15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47'
SENSITIVITY_SHA='6ad3f47e80c205327e9dc2e621a98b5e97098e407523ed3798541e1b07084989'

def sha(data):return hashlib.sha256(data).hexdigest()
