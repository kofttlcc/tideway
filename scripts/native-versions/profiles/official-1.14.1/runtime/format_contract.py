"""Portable frozen format identities; no project paths or filesystem access."""
import hashlib

VERSION='s2-catalog-1.0.0'
CATALOG_SHA='bce98875eb8b5759d820d4ed5b9f4bb41932e4e58ae1aee4b0d7b2a2c02635a5'
A2_MANIFEST_SHA='d8a7baa70102d82d1d3302c93297e9aa87c925c5663fe9fedaa1b9f651a9c029'
S0_MANIFEST_SHA='4e751ab53844a7064ee16666bb5c23e715ba5e457fbd233cff6b3a9c39cf1e12'
SCHEMA_SHA='15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47'
SENSITIVITY_SHA='a79eea34df37e62016f4134af2cca79bbdec48216d2c521a7ad09de00b0a8cc6'

def sha(data):return hashlib.sha256(data).hexdigest()
