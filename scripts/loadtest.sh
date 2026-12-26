#!/usr/bin/env bash
# Step load test for podinfo with k6, run inside the cluster.
# Runs one stage per target rate (default 50,100,200,400,800 req/s, 2 min each), then prints:
#   - k6's view per stage (client side): p50/p95/p99, failed %, dropped requests, PASS/FAIL against the SLO
#   - Prometheus' view per stage (server side, the same metric the SLO rules use) and podinfo's CPU
#   - the highest rate that stayed inside the SLO (99% under 250 ms, < 0.5% failed, nothing dropped)
# Usage: scripts/loadtest.sh                       (about 11 min)
#        STAGES=50,100 STAGE_SECONDS=60 scripts/loadtest.sh   (quick check, about 3 min)
# Heavy stages can trip the latency burn-rate alerts (Discord). That is expected: it is the SLO doing its job.
set -euo pipefail
cd "$(dirname "$0")/.."
STAGES=${STAGES:-50,100,200,400,800}
STAGE_SECONDS=${STAGE_SECONDS:-120}
NS=demo
P=/api/v1/namespaces/observability/pods/prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy
[[ $STAGES =~ ^[0-9]+(,[0-9]+)*$ ]] || { echo "STAGES must look like 50,100,200"; exit 1; }
[[ $STAGE_SECONDS =~ ^[0-9]+$ ]] && [ "$STAGE_SECONDS" -ge 30 ] || { echo "STAGE_SECONDS must be a number >= 30"; exit 1; }
IFS=, read -r -a RATES <<<"$STAGES"
# Prometheus window: the last 3/4 of each stage (90 s for 2-minute stages), so it never reaches into the previous one
WIN=$(( STAGE_SECONDS * 3 / 4 )); [ "$WIN" -gt 90 ] && WIN=90
N=${#RATES[@]}

q() {  # q <promql> <unix time> : first value, rounded to 3 places, or "-"
  kubectl get --raw "$P/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')&time=$2" 2>/dev/null \
    | jq -r '.data.result[0].value[1] // "-" | if . == "-" or . == "NaN" then "-" else (tonumber*1000|round/1000|tostring) end'
}

echo "== Pre-flight"
PHASE=$(kubectl -n $NS get rollout podinfo -o jsonpath='{.status.phase}/{.status.readyReplicas}' 2>/dev/null || echo missing)
[ "${PHASE%%/*}" = Healthy ] || { echo "podinfo Rollout is $PHASE, wait until it is Healthy"; exit 1; }
kubectl -n $NS get networkpolicy k6 >/dev/null 2>&1 \
  || { echo "NetworkPolicy demo/k6 missing: is the traffic app synced with main?"; exit 1; }
echo "podinfo Rollout $PHASE ready; stages ${STAGES} req/s, ${STAGE_SECONDS}s each"

echo "== Start k6"
kubectl -n $NS delete job k6-loadtest --ignore-not-found --wait=true >/dev/null
kubectl -n $NS create configmap k6-script --from-file=k6-script.js=loadtest/k6-script.js \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
# Fill the stage settings into the Job with sed. (kubectl set env --local prints nothing when the values
# equal the file's defaults, which made the default run fail with "no objects passed to apply".)
sed -e "s|{ name: STAGES, value: \"[^\"]*\" }|{ name: STAGES, value: \"$STAGES\" }|" \
    -e "s|{ name: STAGE_SECONDS, value: \"[^\"]*\" }|{ name: STAGE_SECONDS, value: \"$STAGE_SECONDS\" }|" \
    loadtest/k6-job.yaml | kubectl apply -f - >/dev/null
UID_=$(kubectl -n $NS get job k6-loadtest -o jsonpath='{.metadata.uid}')
TOTAL=$(( N * STAGE_SECONDS ))
echo "job/k6-loadtest created; about $(( TOTAL / 60 + 1 )) min"

DEADLINE=$(( $(date +%s) + TOTAL + 300 ))
while :; do
  S=$(kubectl -n $NS get job k6-loadtest -o jsonpath='{.status.succeeded}/{.status.failed}' 2>/dev/null || echo /)
  case "$S" in 1/*|*/1) break ;; esac   # succeeded (k6 exit 0) or failed (exit 99 = thresholds crossed)
  [ "$(date +%s)" -gt "$DEADLINE" ] && { echo "k6 did not finish in time"; kubectl -n $NS describe job k6-loadtest | tail -15; exit 1; }
  echo "  $(date +%H:%M:%S) running..."
  sleep 60
done

# select by this Job's UID, so a pod left over from an earlier run is never read
POD=$(kubectl -n $NS get pods -l "batch.kubernetes.io/controller-uid=$UID_" -o jsonpath='{.items[0].metadata.name}')
EXIT=$(kubectl -n $NS get pod "$POD" -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}')
STARTED=$(kubectl -n $NS get pod "$POD" -o jsonpath='{.status.containerStatuses[0].state.terminated.startedAt}')
T0=$(date -d "$STARTED" +%s)

echo "== k6 (client side)"
LOG=$(kubectl -n $NS logs "$POD" 2>&1 || true)
grep -v '^time=' <<<"$LOG" || true
case "$EXIT" in
  0)  echo "k6 exit 0: every stage passed" ;;
  99) echo "k6 exit 99: at least one stage crossed a threshold (expected once the rate is above capacity)" ;;
  *)  echo "k6 exit $EXIT: the test itself failed. k6's errors:"
      grep -E 'level=(error|fatal)' <<<"$LOG" | sed 's/^.*msg=/  /' || echo "  (none logged)"
      kubectl -n $NS delete job k6-loadtest --wait=false >/dev/null; kubectl -n $NS delete configmap k6-script >/dev/null
      echo "(job and configmap deleted)"; exit 1 ;;
esac

echo "== Prometheus (server side, last ${WIN} s of each stage)"
printf '%-9s %-12s %-16s %-14s %s\n' STAGE "SERVED/s" "p95 (server)" "within 250ms" "podinfo CPU (cores)"
for i in "${!RATES[@]}"; do
  T=$(( T0 + (i + 1) * STAGE_SECONDS - 5 ))
  RPS=$(q "sum(rate(http_requests_total{namespace=\"demo\"}[${WIN}s]))" "$T")
  P95=$(q "histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{namespace=\"demo\"}[${WIN}s])))" "$T")
  GOOD=$(q "sum(rate(http_request_duration_seconds_bucket{namespace=\"demo\",le=\"0.25\"}[${WIN}s])) / sum(rate(http_request_duration_seconds_count{namespace=\"demo\"}[${WIN}s]))" "$T")
  CPU=$(q "sum(rate(container_cpu_usage_seconds_total{namespace=\"demo\",container=\"podinfo\"}[${WIN}s]))" "$T")
  [ "$P95" != - ] && P95="$(awk -v v="$P95" 'BEGIN{printf "%.1fms", v*1000}')"
  [ "$GOOD" != - ] && GOOD="$(awk -v v="$GOOD" 'BEGIN{printf "%.2f%%", v*100}')"
  printf '%-9s %-12s %-16s %-14s %s\n' "${RATES[$i]}/s" "$RPS" "$P95" "$GOOD" "$CPU"
done
echo "(server p95 is estimated from histogram buckets, so it is coarser than k6's)"

FIRING=$(kubectl get --raw "$P/api/v1/query?query=$(jq -rn '"ALERTS{alertstate=\"firing\",alertname!=\"Watchdog\"}"|@uri')" \
  | jq -r '[.data.result[].metric.alertname] | unique | join(", ")')
echo "== Alerts firing now: ${FIRING:-none}"

kubectl -n $NS delete job k6-loadtest --wait=false >/dev/null
kubectl -n $NS delete configmap k6-script >/dev/null
echo "== Cleaned up (job and configmap deleted)"
