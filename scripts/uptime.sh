#!/usr/bin/env bash
# Prints how long the AKS cluster has existed and warns after 2 hours (it bills while it exists).
set -euo pipefail
CREATED=$(az aks show -g rg-aks-sre-cluster -n aks-sre --query systemData.createdAt -o tsv 2>/dev/null || true)
if [ -z "$CREATED" ]; then echo "No cluster found: nothing is billing."; exit 0; fi
MIN=$(( ( $(date +%s) - $(date -d "$CREATED" +%s) ) / 60 ))
echo "Cluster aks-sre has been up for $((MIN / 60)) h $((MIN % 60)) min."
if [ "$MIN" -ge 120 ]; then
  echo "WARNING: up for more than 2 hours. Run scripts/down.sh if you are finished."
  exit 1
fi
