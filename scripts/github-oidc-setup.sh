#!/usr/bin/env bash
# Stores the three IDs the drift workflow needs as GitHub repository VARIABLES (not secrets: none of
# them is a credential; the trust is the federated credential in Terraform). Values are never printed.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=ved2278/aks-sre-platform
gh variable set AZURE_CLIENT_ID       -R "$REPO" --body "$(terraform -chdir=infra/terraform/persistent output -raw github_plan_client_id)"
gh variable set AZURE_TENANT_ID       -R "$REPO" --body "$(az account show --query tenantId -o tsv)"
gh variable set AZURE_SUBSCRIPTION_ID -R "$REPO" --body "$(az account show --query id -o tsv)"
gh variable list -R "$REPO" | awk '{print $1}'
