"""Fail if any YAML file in the repo does not parse."""
import pathlib
import sys

import yaml

bad = 0
for p in pathlib.Path(".").rglob("*.y*ml"):
    if ".git" in p.parts:
        continue
    try:
        list(yaml.safe_load_all(p.read_text()))
    except yaml.YAMLError as e:
        bad += 1
        print(f"::error file={p}::{e}")
print(f"checked YAML, {bad} error(s)")
sys.exit(1 if bad else 0)
