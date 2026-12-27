"""Validate custom resources against their CRD schemas, strictly (unknown fields are errors: the API
server would silently drop a misspelt field). The schema version is chosen from each document's apiVersion.
Usage: python3 .github/scripts/check_crd_schemas.py <dir with CRD yamls> <file or dir> [...]
Documents whose kind has no CRD in the directory are skipped (built-in kinds, other operators).
"""
import pathlib
import sys

import jsonschema
import yaml


def strict(s):
    if isinstance(s, dict):
        if "properties" in s and not s.get("x-kubernetes-preserve-unknown-fields") and "additionalProperties" not in s:
            s["additionalProperties"] = False
        for v in s.values():
            strict(v)
    elif isinstance(s, list):
        for v in s:
            strict(v)
    return s


schemas = {}
for f in pathlib.Path(sys.argv[1]).glob("*.yaml"):
    for crd in yaml.safe_load_all(f.read_text()):
        if not crd or crd.get("kind") != "CustomResourceDefinition":
            continue
        group, kind = crd["spec"]["group"], crd["spec"]["names"]["kind"]
        for v in crd["spec"]["versions"]:
            schemas[(f"{group}/{v['name']}", kind)] = strict(v["schema"]["openAPIV3Schema"])

files = []
for arg in sys.argv[2:]:
    p = pathlib.Path(arg)
    files += sorted(p.glob("*.yaml")) if p.is_dir() else [p]
bad = checked = 0
for f in files:
    for doc in yaml.safe_load_all(f.read_text()):
        if not doc:
            continue
        schema = schemas.get((doc.get("apiVersion"), doc.get("kind")))
        if schema is None:
            continue
        checked += 1
        for e in jsonschema.Draft7Validator(schema).iter_errors(doc):
            print(f"::error file={f}::{doc['kind']} {doc['metadata'].get('name')}: {'.'.join(map(str, e.path))}: {e.message}")
            bad += 1
print(f"checked {checked} custom resources: {bad} error(s)")
sys.exit(1 if bad else 0)
