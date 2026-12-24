#!/usr/bin/env bash
# Summarises Kyverno PolicyReports per workload (policies are in Audit mode).
# Pods and ReplicaSets are left out: each failure is shown once, on the workload that owns it.
# kube-system is excluded by the policies themselves (managed by AKS).
set -euo pipefail
json=$(kubectl get policyreports.wgpolicyk8s.io -A -o json)
fails=$(jq -r '.items[] | .metadata.namespace as $ns
  | (.scope.kind // "") as $k | (.scope.name // "") as $n
  | select($k | test("^(Deployment|StatefulSet|DaemonSet|CronJob)$"))
  | .results[]? | select(.result=="fail")
  | "\(.policy)\t\($ns)\t\($k)/\($n)"' <<<"$json" | sort -u)
echo "== Workloads failing each policy"
if [ -z "$fails" ]; then echo "none"; else cut -f1 <<<"$fails" | sort | uniq -c | sort -rn; fi
echo; echo "== Details: policy, namespace, workload"
[ -n "$fails" ] && column -t -s $'\t' <<<"$fails" || true
skips=$(jq '[.items[].results[]? | select(.result=="skip")] | length' <<<"$json")
echo; echo "== Skipped by a PolicyException: $skips result(s)"
