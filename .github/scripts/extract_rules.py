"""Write the spec of every PrometheusRule under a folder as a plain rules file for promtool."""
import pathlib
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
print(f"extracted {n} PrometheusRule object(s)")
sys.exit(0 if n else 1)
