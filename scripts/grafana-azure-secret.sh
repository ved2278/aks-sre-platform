#!/usr/bin/env bash
# Gives Grafana the identity's client ID and the subscription ID for its Azure Monitor data source.
# Neither is a credential (the trust is the federated credential in Terraform), but both are kept
# out of Git and written to a Secret at session start. Safe to rerun.
set -euo pipefail
cd "$(dirname "$0")/.."
CID=$(terraform -chdir=infra/terraform/ephemeral output -raw grafana_identity_client_id)
SUB=$(az account show --query id -o tsv)
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n observability create secret generic grafana-azure \
  --from-literal=AZURE_CLIENT_ID="$CID" --from-literal=AZURE_SUBSCRIPTION_ID="$SUB" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
unset CID SUB
echo "Secret observability/grafana-azure is ready."
