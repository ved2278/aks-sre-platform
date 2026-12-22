#!/usr/bin/env bash
# Creates the AKS cluster (costs about Rs 37/hour while it exists) and connects kubectl.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
terraform -chdir=infra/terraform/ephemeral init -input=false
terraform -chdir=infra/terraform/ephemeral apply
RG=$(terraform -chdir=infra/terraform/ephemeral output -raw resource_group_name)
NAME=$(terraform -chdir=infra/terraform/ephemeral output -raw cluster_name)
az aks get-credentials -g "$RG" -n "$NAME" --overwrite-existing
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -o wide
echo "Cluster is up and billing. Run scripts/down.sh when you finish."
