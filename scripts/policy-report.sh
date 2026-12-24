#!/usr/bin/env bash
# Summarises Kyverno PolicyReports: which workloads fail which policy (policies are in Audit mode).
# Usage: scripts/policy-report.sh          (namespace kube-system and kyverno are excluded by Kyverno)
set -euo pipefail
json=$(kubectl get policyreports.wgpolicyk8s.io -A -o json)
fails=$(jq -r '.items[] | .metadata.namespace as $ns
  | ((.scope.kind // "") + "/" + (.scope.name // "")) as $res
  | .results[]? | select(.result=="fail")
  | "\(.policy)\t\($ns)\t\(if $res=="/" then ((.resources[0].kind // "?")+"/"+(.resources[0].name // "?")) else $res end)"' <<<"$json" | sort -u)
echo "== Failures by policy (unique workloads)"
if [ -z "$fails" ]; then echo "none"; else cut -f1 <<<"$fails" | sort | uniq -c | sort -rn; fi
echo; echo "== Details: policy, namespace, resource"
[ -n "$fails" ] && column -t -s $'\t' <<<"$fails" || true
echo; jq -r '[.items[].summary // {} ] | {pass: (map(.pass // 0)|add), fail: (map(.fail // 0)|add)} | "== Total results: pass \(.pass), fail \(.fail)"' <<<"$json"
