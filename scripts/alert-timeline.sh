#!/usr/bin/env bash
# Usage: scripts/alert-timeline.sh [lookback, default 6h]
# Prints when each alert started and stopped firing (IST), read from Prometheus' ALERTS series.
# Watchdog is excluded. Use it while writing a postmortem: Prometheus keeps only 2 days here.
set -euo pipefail
cd "$(dirname "$0")/.."
LOOKBACK="${1:-6h}"; STEP=30
case "$LOOKBACK" in *h) SECS=$(( ${LOOKBACK%h} * 3600 ));; *m) SECS=$(( ${LOOKBACK%m} * 60 ));; *) echo "lookback like 6h or 90m"; exit 1;; esac
END=$(date +%s); START=$(( END - SECS ))
P=/api/v1/namespaces/observability/pods/prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy
Q='ALERTS%7Balertstate%3D%22firing%22%2Calertname%21%3D%22Watchdog%22%7D'
kubectl get --raw "$P/api/v1/query_range?query=$Q&start=$START&end=$END&step=$STEP" | python3 scripts/alert_timeline.py "$STEP"
