# Usage: source scripts/env.sh
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export ARM_USE_AZUREAD=true
echo "Terraform will use: $(az account show --query name -o tsv)"
