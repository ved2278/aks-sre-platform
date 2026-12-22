terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
  backend "azurerm" {
    resource_group_name  = "rg-portfolio-tfstate"
    storage_account_name = "stved2278tf8842"
    container_name       = "tfstate"
    key                  = "aks-sre-platform/persistent.tfstate"
    use_azuread_auth     = true
  }
}

provider "azurerm" {
  features {}
  storage_use_azuread = true
  # subscription is read from ARM_SUBSCRIPTION_ID (set by scripts/env.sh)
}
