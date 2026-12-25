# shellcheck shell=bash
# Usage: source scripts/env.sh
# Fails early with a clear hint when the Azure CLI session has expired (common in Cloud Shell),
# instead of letting Terraform run with an empty subscription.
if ! ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv 2>/dev/null)" || [ -z "$ARM_SUBSCRIPTION_ID" ]; then
  echo "Azure CLI is not signed in (or the token expired). Run: az login --use-device-code" >&2
  return 1 2>/dev/null || exit 1
fi
export ARM_SUBSCRIPTION_ID
export ARM_USE_AZUREAD=true
echo "Terraform will use: $(az account show --query name -o tsv)"
