"""Validate chaos/*.yaml against the Chaos Mesh CRD schemas, strictly (unknown fields are errors:
the API server would silently drop a misspelt field and run a different experiment).
Usage: python3 .github/scripts/check_chaos.py <dir with chaos-mesh.org_*.yaml CRDs> chaos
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


crds = {}
for f in pathlib.Path(sys.argv[1]).glob("chaos-mesh.org_*.yaml"):
    crd = yaml.safe_load(f.read_text())
    crds[crd["spec"]["names"]["kind"]] = strict(crd["spec"]["versions"][0]["schema"]["openAPIV3Schema"])
bad = 0
for f in sorted(pathlib.Path(sys.argv[2]).glob("*.yaml")):
    for doc in yaml.safe_load_all(f.read_text()):
        schema = crds.get(doc["kind"])
        if schema is None:
            print(f"::error file={f}::unknown kind {doc['kind']}")
            bad += 1
            continue
        for e in jsonschema.Draft7Validator(schema).iter_errors(doc):
            print(f"::error file={f}::{'.'.join(map(str, e.path))}: {e.message}")
            bad += 1
        print(f"{f}: {doc['kind']} checked")
print(f"chaos experiments: {bad} error(s)")
sys.exit(1 if bad else 0)
