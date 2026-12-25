#!/usr/bin/env bash
# Proves the dead-man's switch end to end: Secret present, the operator merged the route into
# Alertmanager's live config, Alertmanager has delivered webhooks, and healthchecks.io says "up".
set -euo pipefail
PASS=0; FAIL=0
ok()  { echo "PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
AM=/api/v1/namespaces/observability/pods/alertmanager-kps-kube-prometheus-stack-alertmanager-0:9093/proxy

kubectl -n observability get secret alertmanager-deadman -o name >/dev/null 2>&1 \
  && ok "Secret alertmanager-deadman exists" || bad "Secret alertmanager-deadman missing (run scripts/deadman-secret.sh)"
CFG=$(kubectl get --raw "$AM/api/v2/status" | jq -r .config.original)
grep -q 'observability/deadman/healthchecks' <<<"$CFG" \
  && ok "route merged into Alertmanager config" || bad "deadman route not in Alertmanager config (AlertmanagerConfig rejected?)"
RCV=$(grep -A6 'name: observability/deadman/healthchecks' <<<"$CFG" || true)
grep -q 'webhook_configs' <<<"$RCV" \
  && ok "receiver is a webhook (URL shown by Alertmanager as <secret>)" || bad "receiver has no webhook config"
SENT=$(kubectl get --raw "$AM/metrics" | awk '/^alertmanager_notifications_total\{.*integration="webhook"/ {s+=$2} END {print s+0}')
FAILED=$(kubectl get --raw "$AM/metrics" | awk '/^alertmanager_notifications_failed_total\{.*integration="webhook"/ {s+=$2} END {print s+0}')
[ "${SENT%.*}" -ge 1 ] && [ "${FAILED%.*}" -eq 0 ] \
  && ok "Alertmanager sent $SENT webhook notification(s), $FAILED failed" || bad "webhook notifications: sent=$SENT failed=$FAILED"

KEY_F=~/.secrets/healthchecks-api-key; URL_F=~/.secrets/healthchecks-ping-url
if [ -s "$KEY_F" ] && [ -s "$URL_F" ]; then
  UUID=$(sed -E 's#^https://hc-ping\.com/##' "$URL_F")
  ST=$(curl -fsS -m 15 -H @- "https://healthchecks.io/api/v3/checks/$UUID" <<<"X-Api-Key: $(cat "$KEY_F")" | jq -r '"\(.status) \(.last_ping)"')
  [ "${ST%% *}" = up ] && ok "healthchecks.io: status=${ST%% *}, last ping ${ST#* }" || bad "healthchecks.io: $ST"
else
  bad "no ~/.secrets/healthchecks-api-key, so healthchecks.io status was not checked"
fi
echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
