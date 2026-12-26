#!/usr/bin/env bash
# Proves OpenCost works and its numbers are right: the exporter is up, Prometheus has a price for
# every node, each node's price matches the Azure list price in gitops/values/opencost.yaml (+-2%),
# and cost per namespace adds up to no more than the cluster total. Prints the top namespaces.
set -euo pipefail
PASS=0; FAIL=0
ok()  { echo "PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
P=/api/v1/namespaces/observability/pods/prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy
q() { kubectl get --raw "$P/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')"; }
declare -A LIST=([Standard_D2ds_v4]=11.3349 [Standard_D4ds_v4]=22.6697)

kubectl -n opencost rollout status deploy/opencost --timeout=60s >/dev/null 2>&1 \
  && ok "OpenCost exporter is available" || bad "OpenCost exporter not available"
NODES=$(kubectl get nodes --no-headers | wc -l)
PRICED=$(q 'count(max by (node) (node_total_hourly_cost))' | jq -r '.data.result[0].value[1] // 0')
[ "$PRICED" = "$NODES" ] && ok "every node has a price ($PRICED of $NODES)" || bad "priced nodes: $PRICED of $NODES"
while read -r node type price; do
  want=${LIST[$type]:-}
  if [ -z "$want" ]; then bad "$node: no list price recorded for $type"; continue; fi
  awk -v p="$price" -v w="$want" 'BEGIN { exit !(p > w*0.98 && p < w*1.02) }' \
    && ok "$node ($type): ₹$(printf %.3f "$price")/h, list ₹$want/h" || bad "$node ($type): ₹$price/h, list ₹$want/h"
done < <(q 'max by (node, instance_type) (node_total_hourly_cost)' | jq -r '.data.result[] | "\(.metric.node) \(.metric.instance_type) \(.value[1])"')
read -r CLUSTER ALLOC <<<"$(q 'cost:cluster_hourly:sum' | jq -r '.data.result[0].value[1] // "nan"') $(q 'sum(cost:namespace_hourly:sum)' | jq -r '.data.result[0].value[1] // "nan"')"
awk -v c="$CLUSTER" -v a="$ALLOC" 'BEGIN { exit !(a > 0 && a <= c) }' \
  && ok "namespaces ₹$(printf %.2f "$ALLOC")/h of cluster ₹$(printf %.2f "$CLUSTER")/h (idle ₹$(awk -v c="$CLUSTER" -v a="$ALLOC" 'BEGIN{printf "%.2f", c-a}')/h)" \
  || bad "allocation ₹$ALLOC/h vs cluster ₹$CLUSTER/h"
echo "-- top namespaces, ₹/hour:"
q 'topk(5, cost:namespace_hourly:sum)' | jq -r '.data.result | sort_by(-(.value[1]|tonumber))[] | "   \(.metric.namespace)  \(.value[1]|tonumber*100|round/100)"'
echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
