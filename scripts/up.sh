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

# Wait for the apps the game-day and check scripts need (on a new cluster Argo CD takes about 5-10
# minutes; podinfo comes last because it waits for the Prometheus CRDs). Not fatal: those scripts check again.
WANT="kube-prometheus-stack slo traffic podinfo podinfo-rollout argo-rollouts chaos-mesh blackbox-exporter sre-agent"
echo "Waiting for Argo CD to sync: $WANT (up to 12 min)..."
for _ in $(seq 72); do
  NOT=""
  for a in $WANT; do
    S=$(kubectl -n argocd get application "$a" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || echo missing)
    [ "$S" = Synced/Healthy ] || NOT="$NOT $a=$S"
  done
  [ -z "$NOT" ] && { echo "Apps Synced/Healthy."; break; }
  sleep 10
done
[ -z "$NOT" ] || echo "Still syncing after 12 min:$NOT"
./scripts/agent-secrets.sh   # sre-agent: Discord, LLM key (llm sessions) and optional GitHub token

echo "Cluster is up and billing (about Rs 37/hour). Check with scripts/uptime.sh; run scripts/down.sh when you finish."
