#!/usr/bin/env bash
# Says whether the AKS cluster exists (it bills while it exists) and warns after 2 hours.
# Only Azure's own "not found" answer counts as "nothing is billing"; any other error
# (for example an expired sign-in) is reported as UNKNOWN with exit code 2.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh >/dev/null
RG=rg-aks-sre-cluster
if ! STATE=$(az aks show -g "$RG" -n aks-sre --query provisioningState -o tsv 2>&1); then
  if grep -qiE "ResourceNotFound|ResourceGroupNotFound|was not found|could not be found" <<<"$STATE"; then
    echo "No cluster found: nothing is billing."; exit 0
  fi
  echo "ERROR: could not check the cluster, so billing status is UNKNOWN:" >&2
  tail -3 <<<"$STATE" >&2
  exit 2
fi
# az aks show does not return systemData, so read the creation time from ARM directly.
CREATED=$(az rest --method get \
  --url "https://management.azure.com/subscriptions/{subscriptionId}/resourceGroups/$RG/resources?\$expand=createdTime&\$filter=resourceType%20eq%20'Microsoft.ContainerService/managedClusters'&api-version=2021-04-01" \
  --query "value[0].createdTime" -o tsv 2>/dev/null || true)
if [ -z "$CREATED" ]; then
  echo "Cluster aks-sre EXISTS (state: $STATE) and is billing. Age unknown."; exit 1
fi
MIN=$(( ( $(date +%s) - $(date -d "$CREATED" +%s) ) / 60 ))
echo "Cluster aks-sre EXISTS (state: $STATE) and has been up for $((MIN / 60)) h $((MIN % 60)) min."
if [ "$MIN" -ge 120 ]; then
  echo "WARNING: up for more than 2 hours. Run scripts/down.sh if you are finished."
  exit 1
fi
