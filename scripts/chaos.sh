#!/usr/bin/env bash
# Game day with Chaos Mesh: runs one experiment from chaos/ in the middle of a k6 run, then judges it.
#   scripts/chaos.sh pod-kill        kill 1 of the 4 podinfo pods
#   scripts/chaos.sh network-delay   add 300 ms to one podinfo pod's traffic for 90 s
# k6 sends 50 req/s for 3 stages of 100 s: baseline, chaos (fault injected 5 s into it), recovery.
# About 6 minutes. Only the demo namespace can be targeted (Chaos Mesh namespace filter).
set -euo pipefail
cd "$(dirname "$0")/.."
EXP=${1:-}
case "$EXP" in
  pod-kill)      FILE=chaos/pod-kill.yaml;      KIND=podchaos;     NAME=podinfo-pod-kill ;;
  network-delay) FILE=chaos/network-delay.yaml; KIND=networkchaos; NAME=podinfo-network-delay ;;
  *) echo "usage: $0 pod-kill|network-delay"; exit 2 ;;
esac
NS=demo
STAGE=100
LOG=$(mktemp)
cleanup() { kubectl -n $NS delete "$KIND" "$NAME" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo "== Pre-flight"
kubectl -n chaos-mesh rollout status deploy/chaos-controller-manager --timeout=60s >/dev/null \
  || { echo "Chaos Mesh controller not ready (is the chaos-mesh app synced?)"; exit 1; }
kubectl -n chaos-mesh rollout status ds/chaos-daemon --timeout=60s >/dev/null \
  || { echo "chaos-daemon not ready"; exit 1; }
[ "$(kubectl get ns $NS -o jsonpath='{.metadata.annotations.chaos-mesh\.org/inject}')" = enabled ] \
  || { echo "namespace $NS lacks chaos-mesh.org/inject=enabled (podinfo app not synced?)"; exit 1; }
PHASE=$(kubectl -n $NS get rollout podinfo -o jsonpath='{.status.phase}/{.status.readyReplicas}' 2>/dev/null || echo missing)
[ "$PHASE" = Healthy/4 ] || { echo "podinfo Rollout is $PHASE, need Healthy/4"; exit 1; }
cleanup
echo "Chaos Mesh ready, demo opted in, podinfo $PHASE ready; experiment: $EXP"

echo "== Start k6 (50 req/s: baseline ${STAGE}s, chaos ${STAGE}s, recovery ${STAGE}s)"
STAGES=50,50,50 STAGE_SECONDS=$STAGE ./scripts/loadtest.sh >"$LOG" 2>&1 &
K6=$!
T0=""
for _ in $(seq 60); do
  T0=$(kubectl -n $NS get pods -l app=k6 -o jsonpath='{.items[0].status.containerStatuses[0].state.running.startedAt}' 2>/dev/null || true)
  [ -n "$T0" ] && break
  sleep 2
done
[ -n "$T0" ] || { echo "k6 pod did not start"; wait $K6 || true; cat "$LOG"; exit 1; }
T0=$(date -d "$T0" +%s)
WAIT=$(( T0 + STAGE + 5 - $(date +%s) ))
echo "k6 running; injecting the fault in ${WAIT}s"
[ "$WAIT" -gt 0 ] && sleep "$WAIT"

echo "== Inject $EXP at $(date +%H:%M:%S)"
BEFORE=$(kubectl -n $NS get pods -l app.kubernetes.io/name=podinfo -o jsonpath='{.items[*].metadata.name}')
kubectl apply -f "$FILE" >/dev/null
INJ=$(date +%s)
VERDICT=PASS
if [ "$EXP" = pod-kill ]; then
  NEW=""
  for _ in $(seq 60); do
    sleep 1
    NOW=$(kubectl -n $NS get pods -l app.kubernetes.io/name=podinfo -o jsonpath='{.items[*].metadata.name}')
    NEW=$(comm -13 <(tr ' ' '\n' <<<"$BEFORE" | sort) <(tr ' ' '\n' <<<"$NOW" | sort) | head -1)
    [ -n "$NEW" ] && break
  done
  KILLED=$(comm -23 <(tr ' ' '\n' <<<"$BEFORE" | sort) <(tr ' ' '\n' <<<"$NOW" | sort) | head -1)
  # recovery = until the replacement pod itself reports Ready (not the Rollout's cached count)
  if [ -n "$NEW" ] && kubectl -n $NS wait --for=condition=Ready "pod/$NEW" --timeout=120s >/dev/null 2>&1; then
    REC=$(( $(date +%s) - INJ ))
    echo "killed ${KILLED:-?}; replacement $NEW Ready ${REC}s after the kill"
  else
    REC=""; echo "no Ready replacement pod within 120s"; VERDICT=FAIL
  fi
else
  ST=""
  for _ in $(seq 15); do
    sleep 2
    ST=$(kubectl -n $NS get networkchaos "$NAME" -o jsonpath='{.status.conditions[?(@.type=="AllInjected")].status}' 2>/dev/null || true)
    [ "$ST" = True ] && break
  done
  TARGET=$(kubectl -n $NS get networkchaos "$NAME" -o jsonpath='{.status.experiment.containerRecords[0].id}' 2>/dev/null || true)
  if [ "$ST" = True ]; then echo "300 ms delay injected on ${TARGET:-one pod} (ends by itself after 90s)"
  else echo "Chaos Mesh did not report AllInjected within 30s:"; kubectl -n $NS describe networkchaos "$NAME" | tail -15; VERDICT=FAIL; fi
fi

echo "== Waiting for k6 to finish"
wait $K6 || true
if [ "$EXP" = network-delay ]; then
  RECOV=$(kubectl -n $NS get networkchaos "$NAME" -o jsonpath='{.status.conditions[?(@.type=="AllRecovered")].status}' 2>/dev/null || true)
  if [ "$RECOV" = True ]; then echo "delay removed by Chaos Mesh (AllRecovered)"; else echo "delay NOT reported as recovered"; VERDICT=FAIL; fi
fi
sed -n '/^== k6/,$p' "$LOG"
echo "(k6 and Prometheus rows: 1 = baseline, 2 = chaos, 3 = recovery)"

# k6 rows: rate rps sent p50 p95 p99 <250ms failed% dropped result
row() { grep -E '^[0-9]+ +rps ' "$LOG" | sed -n "${1}p"; }
col() { awk -v c="$2" '{v=$c; gsub("%","",v); print v}' <<<"$1"; }
R1=$(row 1); R2=$(row 2); R3=$(row 3)
[ -n "$R3" ] || { echo "== Verdict: FAIL (no k6 results)"; exit 1; }
IN1=$(col "$R1" 7); IN2=$(col "$R2" 7); FAIL2=$(col "$R2" 8)
[ "$(col "$R1" 10)" = PASS ] || { echo "baseline stage did not pass, the result is not meaningful"; VERDICT=FAIL; }
[ "$(col "$R3" 10)" = PASS ] || { echo "recovery stage did not pass: podinfo did not recover"; VERDICT=FAIL; }
# server side, chaos stage: the 'within 250ms' column of the Prometheus table's 2nd row
SRV2=$(sed -n '/^== Prometheus/,/^(server/p' "$LOG" | grep -E '^[0-9]+/s' | sed -n 2p | awk '{print $4}')
if [ "$EXP" = pod-kill ]; then
  awk -v f="$FAIL2" 'BEGIN{exit !(f < 0.5)}' || { echo "chaos stage: ${FAIL2}% failed (availability budget 0.5%)"; VERDICT=FAIL; }
  echo "== Verdict: $VERDICT (replacement Ready in ${REC:--}s; ${FAIL2}% of requests failed during the fault; availability SLO allows 0.5%)"
else
  # the fault must reach users: fewer requests under 250 ms than in the baseline
  if awk -v a="$IN1" -v b="$IN2" 'BEGIN{exit !(b < a)}'; then
    BREACH=$(awk -v b="$IN2" 'BEGIN{print (b < 99) ? "below the 99% latency SLO" : "still inside the 99% latency SLO"}')
    echo "chaos stage, client (k6): ${IN2}% of requests under 250 ms (baseline ${IN1}%), ${BREACH}"
    echo "chaos stage, server (Prometheus): ${SRV2:-?} under 250 ms"
  else
    echo "chaos stage: no extra slow requests seen by k6 (${IN2}% vs ${IN1}%): the delay did not reach users"; VERDICT=FAIL
  fi
  # Did client-side monitoring catch it? (synthetic probe, gitops/manifests/slo/synthetic-probe*.yaml)
  P=/api/v1/namespaces/observability/pods/prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy
  pq() { kubectl get --raw "$P/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')" 2>/dev/null | jq -r '.data.result[0].value[1] // "none"'; }
  LOW=$(pq 'min(min_over_time(podinfo:synthetic_pod_probe_good:ratio_1m[6m]))')
  SVC=$(pq 'min_over_time(podinfo:synthetic_probe_good:ratio_1m[6m])')
  FIRED=$(pq 'max_over_time(ALERTS{alertname="PodinfoSyntheticLatencyHigh",alertstate="firing"}[6m])')
  if [ "$FIRED" = 1 ]; then
    echo "synthetic probe: worst pod $(awk -v v="$LOW" 'BEGIN{printf "%.0f%%", v*100}') under 250 ms (Service probe $(awk -v v="$SVC" 'BEGIN{printf "%.0f%%", v*100}')); PodinfoSyntheticLatencyHigh FIRED (Discord)"
  elif [ "$LOW" = none ]; then
    echo "synthetic probe: no data (is the blackbox-exporter app synced?)"; VERDICT=FAIL
  else
    echo "synthetic probe: worst pod $(awk -v v="$LOW" 'BEGIN{printf "%.0f%%", v*100}') under 250 ms, but the alert did NOT fire"; VERDICT=FAIL
  fi
  echo "== Verdict: $VERDICT (fault reached the client, the synthetic probe alerted, Chaos Mesh removed it after 90 s, recovery inside the SLO)"
  echo "   podinfo times its own handler, so network delay does not show in the server-side SLI;"
  echo "   the synthetic probe measures from outside the pod and does (see README 'Chaos experiments')."
fi
[ "$VERDICT" = PASS ]
