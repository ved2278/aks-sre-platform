#!/usr/bin/env bash
# Optional dead-man's switch: creates Secret observability/alertmanager-deadman from the
# healthchecks.io ping URL kept only in Cloud Shell (~/.secrets/healthchecks-ping-url, chmod 600).
# Not configured or malformed = prints a note and exits 0 (up.sh carries on; Alertmanager runs unchanged).
set -euo pipefail
F=~/.secrets/healthchecks-ping-url
if [ ! -s "$F" ]; then
  echo "Dead-man's switch: not configured (optional). Set-up steps: README, 'Dead-man's switch'."
  exit 0
fi
# A wrong value must not stop up.sh halfway (the cluster is already billing): warn and skip.
grep -qE '^https://hc-ping\.com/[0-9a-f-]{36}$' "$F" || {
  echo "WARN: $F is not a ping URL like https://hc-ping.com/<uuid>; dead-man's switch skipped." >&2; exit 0; }
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n observability create secret generic alertmanager-deadman --from-file=url="$F" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
echo "Secret observability/alertmanager-deadman is ready."
