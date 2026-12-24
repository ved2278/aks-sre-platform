#!/usr/bin/env python3
"""Print when each alert started and stopped firing, from Prometheus' own ALERTS series.

Usage (from scripts/alert-timeline.sh, or directly):
    kubectl get --raw "<prometheus-proxy>/api/v1/query_range?..." | python3 scripts/alert_timeline.py 30

Prometheus keeps 2 days of data in this cluster, so run it on the day of the incident.

>>> runs([[0, "1"], [30, "1"], [60, "1"], [300, "1"], [330, "1"]], step=30)
[(0, 60), (300, 330)]
>>> runs([], step=30)
[]
>>> sample = {"data": {"result": [
...   {"metric": {"alertname": "RagAskAvailabilityFastBurn", "severity": "critical", "slo": "rag-ask-availability"},
...    "values": [[1798000000, "1"], [1798000030, "1"], [1798000060, "1"]]}]}}
>>> for row in timeline(sample, step=30): print(row)
('RagAskAvailabilityFastBurn', 'critical', 'rag-ask-availability', 1798000000, 1798000060)
"""
import json
import sys
from datetime import datetime, timezone, timedelta

IST = timezone(timedelta(hours=5, minutes=30))


def runs(values, step):
    """Group sample timestamps into continuous firing periods (a gap of more than 2 steps ends a period)."""
    out, start, prev = [], None, None
    for ts, _ in values:
        ts = int(float(ts))
        if start is None:
            start = prev = ts
        elif ts - prev > 2 * step:
            out.append((start, prev))
            start = ts
        prev = ts
    if start is not None:
        out.append((start, prev))
    return out


def timeline(data, step):
    rows = []
    for series in data["data"]["result"]:
        m = series["metric"]
        for a, b in runs(series["values"], step):
            rows.append((m.get("alertname", "?"), m.get("severity", ""), m.get("slo", ""), a, b))
    return sorted(rows, key=lambda r: r[3])


def fmt(ts):
    return datetime.fromtimestamp(ts, IST).strftime("%d %b %H:%M:%S")


if __name__ == "__main__":
    step = int(sys.argv[1]) if len(sys.argv) > 1 else 30
    rows = timeline(json.load(sys.stdin), step)
    if not rows:
        print("No alerts fired in this window.")
    for name, sev, slo, a, b in rows:
        mins = (b - a) / 60
        print(f"{fmt(a)} → {fmt(b)} IST  ({mins:4.1f} min)  {name:34} {sev:8} {slo}")
