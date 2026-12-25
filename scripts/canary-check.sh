#!/usr/bin/env bash
# Checks the canary set-up is healthy before a game day: controller up, Rollout stable with all pods,
# the chart's Deployment scaled to 0, both Argo CD apps synced, and the analysis query returning data
# for the current pods (proves the pod label and traffic exist).
set -euo pipefail
PASS=0; FAIL=0
ok()  { echo "PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
P=/api/v1/namespaces/observability/pods/prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy

kubectl -n argo-rollouts rollout status deploy/argo-rollouts --timeout=60s >/dev/null 2>&1 \
  && ok "Argo Rollouts controller is available" || bad "Argo Rollouts controller not available"
read -r PHASE READY HASH STABLE <<<"$(kubectl -n demo get rollout podinfo \
  -o jsonpath='{.status.phase} {.status.readyReplicas} {.status.currentPodHash} {.status.stableRS}' 2>/dev/null || echo "- - - -")"
[ "$PHASE" = Healthy ] && [ "$READY" = 4 ] && [ "$HASH" = "$STABLE" ] \
  && ok "Rollout podinfo Healthy, 4/4 ready, stable=$STABLE" || bad "Rollout podinfo: phase=$PHASE ready=$READY current=$HASH stable=$STABLE"
DEP=$(kubectl -n demo get deploy podinfo -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "?")
[ "$DEP" = 0 ] && ok "chart Deployment scaled to 0 (pods run under the Rollout)" || bad "Deployment podinfo replicas=$DEP (expected 0)"
for app in podinfo podinfo-rollout; do
  S=$(kubectl -n argocd get application "$app" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || echo "missing")
  [ "${S%%/*}" = Synced ] && ok "Argo CD $app: $S" || bad "Argo CD $app: $S"
done
Q="sum(rate(http_requests_total{namespace=\"demo\",pod=~\"podinfo-${HASH}-.*\"}[2m]))"
RPS=$(kubectl get --raw "$P/api/v1/query?query=$(jq -rn --arg q "$Q" '$q|@uri')" | jq -r '.data.result[0].value[1] // "none"')
[ "$RPS" != none ] && ok "analysis query sees the stable pods: ${RPS} req/s" || bad "analysis query returned no data for hash $HASH"
echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
