#!/usr/bin/env bash
# Follows a podinfo canary release every 15 s until it finishes (Healthy) or is rolled back (Degraded).
# Usage: scripts/canary-watch.sh [max-minutes, default 20]
set -uo pipefail
END=$(( $(date +%s) + ${1:-20} * 60 ))
while [ "$(date +%s)" -lt "$END" ]; do
  R=$(kubectl -n demo get rollout podinfo -o json 2>/dev/null) || { echo "Rollout podinfo not found"; exit 1; }
  read -r PHASE STEP ABORT <<<"$(jq -r '"\(.status.phase) \(.status.currentStepIndex // "-") \(.status.abort // false)"' <<<"$R")"
  PODS=$(kubectl -n demo get pods -l app.kubernetes.io/name=podinfo -L rollouts-pod-template-hash --no-headers 2>/dev/null \
    | awk -v s="$(jq -r .status.stableRS <<<"$R")" '{ if ($NF==s) st++; else ca++ } END { printf "stable=%d canary=%d", st, ca }')
  AR=$(kubectl -n demo get analysisrun --sort-by=.metadata.creationTimestamp -o jsonpath='{range .items[-1:]}{.metadata.name} {.status.phase}{end}' 2>/dev/null)
  printf '%s  phase=%-11s step=%-2s abort=%-5s %-20s analysis: %s\n' "$(date +%H:%M:%S)" "$PHASE" "$STEP" "$ABORT" "$PODS" "${AR:-none}"
  case "$PHASE" in
    Healthy) [ "$ABORT" = false ] && { echo "Release finished: all pods on the new version."; exit 0; } ;;
    Degraded) echo "Rolled back automatically: $(jq -r '.status.message // ""' <<<"$R")"; exit 0 ;;
  esac
  sleep 15
done
echo "Stopped watching after ${1:-20} min."
