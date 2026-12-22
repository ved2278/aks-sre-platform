#!/usr/bin/env bash
# Destroys the AKS cluster and everything in its resource groups. Persistent layer is untouched.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
terraform -chdir=infra/terraform/ephemeral destroy
echo "Checking nothing billable is left behind..."
az group list --query "[?starts_with(name,'rg-aks-sre-cluster') || starts_with(name,'MC_')].name" -o tsv
echo "(Empty output above = cluster resources are gone.)"
