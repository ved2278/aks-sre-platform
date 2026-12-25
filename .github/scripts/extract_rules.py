"""Write the spec of every PrometheusRule under a folder as a plain rules file for promtool.

Argo Rollouts AnalysisTemplates with a Prometheus query are written too, as one recording rule per
metric (record "analysis:<metric>", every {{args.X}} replaced by the literal X), so promtool can
check the query and unit tests can prove what it returns."""
import pathlib
import re
import sys

import yaml

src, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
n = 0
for p in src.rglob("*.y*ml"):
    for doc in yaml.safe_load_all(p.read_text()):
        if isinstance(doc, dict) and doc.get("kind") == "PrometheusRule":
            n += 1
            (out / f"{doc['metadata']['name']}.yaml").write_text(yaml.safe_dump(doc["spec"]))
        elif isinstance(doc, dict) and doc.get("kind") == "AnalysisTemplate":
            rules = []
            for m in doc["spec"].get("metrics", []):
                q = m.get("provider", {}).get("prometheus", {}).get("query")
                if q:
                    q = re.sub(r"\{\{\s*args\.([\w-]+)\s*\}\}", r"\1", q)
                    rules.append({"record": "analysis:" + m["name"].replace("-", "_"), "expr": q})
            if rules:
                n += 1
                (out / f"{doc['metadata']['name']}.yaml").write_text(
                    yaml.safe_dump({"groups": [{"name": doc["metadata"]["name"], "rules": rules}]}))
print(f"extracted {n} PrometheusRule/AnalysisTemplate object(s)")
sys.exit(0 if n else 1)
