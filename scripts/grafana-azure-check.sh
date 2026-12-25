#!/usr/bin/env bash
# Verifies Grafana's Workload Identity: the token is projected into the pod, no client secret exists,
# and the Azure Monitor data source authenticates (Grafana's own health check).
set -uo pipefail
POD=$(kubectl -n observability get pod -l app.kubernetes.io/name=grafana -o jsonpath='{.items[0].metadata.name}')
echo "== Injected by the Workload Identity webhook (values hidden):"
kubectl -n observability exec "$POD" -c grafana -- env | grep -oE '^AZURE_(CLIENT_ID|TENANT_ID|FEDERATED_TOKEN_FILE|AUTHORITY_HOST)=' | sort
kubectl -n observability exec "$POD" -c grafana -- env | grep -q '^AZURE_CLIENT_SECRET=' && echo "FAIL: a client secret is present" || echo "no AZURE_CLIENT_SECRET (good)"
PW=$(kubectl -n observability get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d)
kubectl -n observability port-forward "pod/$POD" 3300:3000 >/dev/null 2>&1 & PF=$!; sleep 4
echo "== Azure Monitor data source health:"
curl -s -u "admin:$PW" localhost:3300/api/datasources/uid/azure-monitor/health; echo
kill $PF 2>/dev/null; unset PW
