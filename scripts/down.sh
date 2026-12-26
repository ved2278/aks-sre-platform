#!/usr/bin/env bash
# Destroys the AKS cluster and everything in its resource groups. Persistent layer is untouched.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
TF=infra/terraform/ephemeral
RG=rg-aks-sre-cluster

# 1. Drain the user-pool nodes before Terraform deletes the pools. Letting AKS drain them
#    during the pool delete took 20m22s and 20m26s; after a manual drain the same delete
#    took 27s (measured 25 Dec 2026). A failed drain is not fatal: AKS drains anyway.
if az aks show -g "$RG" -n aks-sre -o none 2>/dev/null; then
  for n in $(kubectl get nodes -l kubernetes.azure.com/mode=user -o name 2>/dev/null); do
    echo "Draining ${n#node/} ..."
    # kubectl repeats "Cannot evict pod ... disruption budget" every 5 s while a PDB-protected pod
    # (e.g. AKS's metrics-server) waits for its other replica; keep that out of the terminal.
    DLOG=$(mktemp)
    if kubectl drain "${n#node/}" --ignore-daemonsets --delete-emptydir-data --timeout=300s >/dev/null 2>"$DLOG"; then
      W=$(grep -c "disruption budget" "$DLOG" || true)
      [ "$W" -gt 0 ] && echo "  drained (waited on PodDisruptionBudgets: ${W} retries, normal)" || echo "  drained"
    else
      echo "WARN: drain of ${n#node/} failed; AKS will drain it during the delete (slower). Last lines:"
      grep -v "client-side throttling" "$DLOG" | tail -3
    fi
    rm -f "$DLOG"
  done
fi

# 2a. Pause the optional dead-man's switch, or healthchecks.io reports the planned teardown as an outage.
./scripts/deadman-pause.sh

# 2. Refresh the storage token so the state save at the end is less likely to get a 401
#    (a Cloud Shell token expired mid-destroy on 25 Dec 2026).
az account get-access-token --resource https://storage.azure.com/ -o none

# 3. Destroy, then prove the state is empty. If the save failed, say how to recover.
if ! terraform -chdir="$TF" destroy; then
  if [ -f "$TF/errored.tfstate" ]; then
    echo "ERROR: Azure resources may be deleted, but Terraform could not save its state." >&2
    echo "Recover: az login --use-device-code; cd $TF; terraform state push errored.tfstate" >&2
    echo "(if it says 'already locked': terraform force-unlock -force <ID>, then push again)" >&2
  fi
  exit 1
fi
LEFT=$(terraform -chdir="$TF" state list | wc -l)
if [ "$LEFT" -ne 0 ]; then echo "ERROR: $LEFT resources are still in Terraform state." >&2; exit 1; fi

echo "Checking nothing billable is left behind..."
az group list --query "[?starts_with(name,'$RG') || starts_with(name,'MC_')].name" -o tsv
echo "(Empty output above = cluster resources are gone.)"
