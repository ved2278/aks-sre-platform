#!/usr/bin/env bash
# Sends the sre-agent a TEST alert (label test=true: it diagnoses and posts to Discord, but never opens a PR)
# and shows its log. Usage: scripts/agent-check.sh
set -euo pipefail
NS=sre-agent
kubectl -n $NS rollout status deploy/sre-agent --timeout=60s >/dev/null || { echo "sre-agent not ready"; exit 1; }
kubectl -n $NS port-forward svc/sre-agent 18080:8080 >/dev/null 2>&1 &
PF=$!; trap 'kill $PF 2>/dev/null || true' EXIT
for _ in $(seq 20); do curl -fs http://127.0.0.1:18080/healthz >/dev/null 2>&1 && break; sleep 0.5; done
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
curl -fsS -X POST http://127.0.0.1:18080/alert -H 'Content-Type: application/json' -d @- <<JSON
{"alerts":[{"status":"firing","fingerprint":"agent-check-$(date +%s)","startsAt":"$NOW",
  "labels":{"alertname":"PodinfoAvailabilityBudgetFastBurn","severity":"critical","slo":"podinfo-availability","namespace":"demo","test":"true"},
  "annotations":{"summary":"TEST alert from scripts/agent-check.sh","description":"Synthetic alert to check the agent end to end."}}]}
JSON
echo
echo "Waiting for the diagnosis (the CPU model can take 1-2 minutes)..."
for _ in $(seq 60); do
  if grep -q "done PodinfoAvailabilityBudgetFastBurn" <<<"$(kubectl -n $NS logs deploy/sre-agent --since=5m)"; then break; fi
  sleep 5
done
kubectl -n $NS logs deploy/sre-agent --since=5m | tail -8
echo "Check Discord for the message headed 'sre-agent [TEST]'."
