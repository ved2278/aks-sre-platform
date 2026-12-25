#!/usr/bin/env bash
# Creates the AKS cluster (about Rs 37/hour while it exists), connects kubectl,
# installs Argo CD and hands everything in gitops/apps to it.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

terraform -chdir=infra/terraform/ephemeral init -input=false
terraform -chdir=infra/terraform/ephemeral apply
RG=$(terraform -chdir=infra/terraform/ephemeral output -raw resource_group_name)
NAME=$(terraform -chdir=infra/terraform/ephemeral output -raw cluster_name)
./scripts/aks-token.sh
az aks get-credentials -g "$RG" -n "$NAME" --overwrite-existing
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -o wide
./scripts/alert-secret.sh   # Alertmanager Discord webhook (asks once, then reuses ~/.secrets)
./scripts/deadman-secret.sh  # optional dead-man's switch (healthchecks.io ping URL)
./scripts/grafana-azure-secret.sh   # client ID + subscription for Grafana's Workload Identity

echo "Installing Argo CD..."
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace \
  --version "$(cat gitops/bootstrap/ARGOCD_CHART_VERSION)" \
  -f gitops/bootstrap/argocd-values.yaml --wait --timeout 10m
kubectl apply -f gitops/root-app.yaml

echo "Cluster is up and billing (about Rs 37/hour). Check with scripts/uptime.sh; run scripts/down.sh when you finish."
