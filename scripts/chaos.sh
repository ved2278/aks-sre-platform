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
  REC=""
  for _ in $(seq 60); do
    sleep 2
    NOW=$(kubectl -n $NS get pods -l app.kubernetes.io/name=podinfo -o jsonpath='{.items[*].metadata.name}')
    READY=$(kubectl -n $NS get rollout podinfo -o jsonpath='{.status.readyReplicas}')
    [ "$NOW" != "$BEFORE" ] && [ "$READY" = 4 ] && { REC=$(( $(date +%s) - INJ )); break; }
  done
  KILLED=$(comm -23 <(tr ' ' '\n' <<<"$BEFORE" | sort) <(tr ' ' '\n' <<<"$NOW" | sort) | head -1)
  NEW=$(comm -13 <(tr ' ' '\n' <<<"$BEFORE" | sort) <(tr ' ' '\n' <<<"$NOW" | sort) | head -1)
  if [ -n "$REC" ]; then echo "killed ${KILLED:-?}; replacement ${NEW:-?} ready, back to 4/4 in ${REC}s"
  else echo "Rollout not back to 4/4 within 120s"; VERDICT=FAIL; fi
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

# k6 rows: rate rps sent p50 p95 p99 failed% dropped result
row() { grep -E '^[0-9]+ +rps ' "$LOG" | sed -n "${1}p"; }
R1=$(row 1); R2=$(row 2); R3=$(row 3)
[ -n "$R3" ] || { echo "== Verdict: FAIL (no k6 results)"; exit 1; }
FAIL2=$(awk '{gsub("%","",$7); print $7}' <<<"$R2")
# k6 prints µs, ms or s; convert to ms
P95_2=$(awk '{v=$5; if (v ~ /ms$/) {sub("ms","",v)} else if (v ~ /µs$/) {sub("µs","",v); v=v/1000} else if (v ~ /s$/) {sub("s","",v); v=v*1000}; print v}' <<<"$R2")
RES1=$(awk '{print $9}' <<<"$R1"); RES3=$(awk '{print $9}' <<<"$R3")
[ "$RES1" = PASS ] || { echo "baseline stage did not pass, the result is not meaningful"; VERDICT=FAIL; }
[ "$RES3" = PASS ] || { echo "recovery stage did not pass: podinfo did not recover"; VERDICT=FAIL; }
if [ "$EXP" = pod-kill ]; then
  awk -v f="$FAIL2" 'BEGIN{exit !(f < 1)}' || { echo "chaos stage: ${FAIL2}% failed (budget < 1%)"; VERDICT=FAIL; }
  echo "== Verdict: $VERDICT (pod replaced in ${REC:--}s; ${FAIL2}% of requests failed during the chaos stage; SLO budget is 1%)"
else
  if awk -v p="$P95_2" 'BEGIN{exit !(p > 250)}'; then
    echo "chaos stage: k6 p95 ${P95_2}ms, above the 250 ms target, so users would feel it"
  else echo "chaos stage: k6 p95 ${P95_2}ms, the delay did not reach users (injection failed?)"; VERDICT=FAIL; fi
  echo "== Verdict: $VERDICT (fault seen by the client, removed after 90s, recovery stage inside the SLO)"
  echo "   Compare the Prometheus 'within 250ms' column for row 2: podinfo measures its own handler time,"
  echo "   so a slow network is invisible to the server-side SLI. See README 'Chaos experiments'."
fi
[ "$VERDICT" = PASS ]
