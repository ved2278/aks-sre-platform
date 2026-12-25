#!/usr/bin/env bash
# Verifies Grafana's Workload Identity end to end, without printing any IDs:
#   1. the webhook projected a service-account token into the pod, and no client secret exists
#   2. Grafana's data-source health check reaches Azure Monitor and Resource Graph
#   3. a real metric query (AKS node CPU) returns data points
# The Grafana image has no shell tools, so the pod spec is read instead of running `env` inside it.
set -uo pipefail
NS=observability
POD=$(kubectl -n $NS get pod -l app.kubernetes.io/name=grafana -o jsonpath='{.items[0].metadata.name}')
echo "== 1. Pod spec (names only)"
kubectl -n $NS get pod "$POD" -o jsonpath='{range .spec.containers[?(@.name=="grafana")].env[*]}{.name}{"\n"}{end}' | grep -E '^AZURE_' | sort | sed 's/^/   env: /'
kubectl -n $NS get pod "$POD" -o jsonpath='{range .spec.containers[?(@.name=="grafana")].envFrom[*]}{.secretRef.name}{"\n"}{end}' | sed 's/^/   envFrom secret: /'
kubectl -n $NS get pod "$POD" -o jsonpath='{.spec.volumes[*].name}' | tr ' ' '\n' | grep -i azure | sed 's/^/   token volume: /'
grep -q AZURE_CLIENT_SECRET <<<"$(kubectl -n $NS get pod "$POD" -o yaml)" && echo "   FAIL: a client secret is configured" || echo "   no AZURE_CLIENT_SECRET anywhere in the pod spec (good)"
PW=$(kubectl -n $NS get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d)
kubectl -n $NS port-forward "pod/$POD" 3300:3000 >/dev/null 2>&1 & PF=$!; sleep 4
echo "== 2. Data source health"
curl -s -u "admin:$PW" localhost:3300/api/datasources/uid/azure-monitor/health | python3 -c '
import sys,json; d=json.load(sys.stdin); print("   status:", d.get("status"))
for l in d.get("details",{}).get("verboseMessage","").splitlines(): print("  ", l)'
echo "   (No Log Analytics workspace exists on purpose: it would cost money. Metrics and Resource Graph are what we use.)"
echo "== 3. Metric query: AKS node CPU, last 30 min"
SUB=$(az account show --query id -o tsv)
Q=$(python3 - "$SUB" <<'PY'
import json,sys
r={"subscription":sys.argv[1],"resourceGroup":"rg-aks-sre-cluster","metricNamespace":"microsoft.containerservice/managedclusters","resourceName":"aks-sre","region":"centralindia"}
print(json.dumps({"from":"now-30m","to":"now","queries":[{"refId":"A","datasource":{"uid":"azure-monitor"},"queryType":"Azure Monitor",
 "subscription":sys.argv[1],"azureMonitor":{"resources":[r],"metricNamespace":r["metricNamespace"],"metricName":"node_cpu_usage_percentage","aggregation":"Average","timeGrain":"auto"}}]}))
PY
)
curl -s -u "admin:$PW" -H 'Content-Type: application/json' -X POST localhost:3300/api/ds/query -d "$Q" | python3 -c '
import sys,json
d=json.load(sys.stdin); a=d.get("results",{}).get("A",{})
if a.get("error"): print("   FAIL:", a["error"][:200]); sys.exit()
vals=[v for f in a.get("frames",[]) for v in (f.get("data",{}).get("values",[[],[]])[1] or []) if v is not None]
print("   data points: %d, latest node CPU: %s%%" % (len(vals), round(vals[-1],1) if vals else "n/a"))'
kill $PF 2>/dev/null; unset PW SUB Q
