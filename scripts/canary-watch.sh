#!/usr/bin/env bash
# Follows a podinfo canary release every 15 s until it finishes (new version promoted) or is rolled
# back (Degraded). Start it right after pushing the commit: it first waits for Argo CD to apply the
# change, so a Rollout that is still Healthy on the OLD version is never reported as "finished".
# Usage: scripts/canary-watch.sh [max-minutes, default 20]
set -uo pipefail
END=$(( $(date +%s) + ${1:-20} * 60 ))
get() { kubectl -n demo get rollout podinfo -o json 2>/dev/null; }
R=$(get) || { echo "Rollout podinfo not found"; exit 1; }
START_STABLE=$(jq -r .status.stableRS <<<"$R")
if [ "$(jq -r .status.currentPodHash <<<"$R")" = "$START_STABLE" ]; then
  echo "Waiting for the new version (stable is $START_STABLE; Argo CD can take up to 3 min to apply a push)..."
  until [ "$(get | jq -r .status.currentPodHash)" != "$START_STABLE" ]; do
    [ "$(date +%s)" -ge "$END" ] && { echo "No new version appeared. Was the commit pushed and synced?"; exit 1; }
    sleep 5
  done
fi
echo "New version $(get | jq -r .status.currentPodHash) is rolling out (stable: $START_STABLE)."
while [ "$(date +%s)" -lt "$END" ]; do
  R=$(get) || { echo "Rollout podinfo not found"; exit 1; }
  read -r PHASE STEP ABORT STABLE <<<"$(jq -r '"\(.status.phase) \(.status.currentStepIndex // "-") \(.status.abort // false) \(.status.stableRS)"' <<<"$R")"
  PODS=$(kubectl -n demo get pods -l app.kubernetes.io/name=podinfo -L rollouts-pod-template-hash --no-headers 2>/dev/null \
    | awk -v s="$STABLE" '{ if ($NF==s) st++; else ca++ } END { printf "stable=%d canary=%d", st, ca }')
  AR=$(kubectl -n demo get analysisrun --sort-by=.metadata.creationTimestamp -o jsonpath='{range .items[-1:]}{.metadata.name} {.status.phase}{end}' 2>/dev/null)
  printf '%s  phase=%-11s step=%-2s abort=%-5s %-20s analysis: %s\n' "$(date +%H:%M:%S)" "$PHASE" "$STEP" "$ABORT" "$PODS" "${AR:-none}"
  case "$PHASE" in
    Healthy) [ "$ABORT" = false ] && [ "$STABLE" != "$START_STABLE" ] && { echo "Release finished: all pods on the new version ($STABLE)."; exit 0; } ;;
    Degraded) echo "Rolled back automatically: $(jq -r '.status.message // ""' <<<"$R")"; exit 0 ;;
  esac
  sleep 15
done
echo "Stopped watching after ${1:-20} min."
