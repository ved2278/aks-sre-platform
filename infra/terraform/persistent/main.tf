resource "azurerm_resource_group" "this" {
  name     = "rg-${var.prefix}-persistent"
  location = var.location
  tags     = var.tags
}

# VNet and subnet are free. With Azure CNI Overlay, only nodes take subnet IPs;
# pods get IPs from a private overlay range, so a /22 is plenty.
resource "azurerm_virtual_network" "this" {
  name                = "vnet-${var.prefix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.10.0.0/16"]
  tags                = var.tags
}

resource "azurerm_subnet" "aks" {
  name                 = "snet-aks-nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.10.0.0/22"]
}

# Control-plane identity lives here so its role assignment survives cluster rebuilds.
resource "azurerm_user_assigned_identity" "aks_control_plane" {
  name                = "id-${var.prefix}-control-plane"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

resource "azurerm_role_assignment" "aks_subnet_network_contributor" {
  scope                = azurerm_subnet.aks.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks_control_plane.principal_id
}

# GitHub Actions -> Azure with OIDC (no stored secret). The drift workflow logs in as this identity:
# GitHub issues a short-lived token for this repository, Entra ID trusts it through the federated
# credentials below, and the identity can only READ (plan, never apply). No cost.
data "azurerm_resource_group" "tfstate" {
  name = "rg-portfolio-tfstate"
}

locals {
  # Built from the resource group ID rather than a storage-account data source, which would try to
  # list the account keys (a permission this read-only identity must not have).
  tfstate_container_id = "${data.azurerm_resource_group.tfstate.id}/providers/Microsoft.Storage/storageAccounts/stved2278tf8842/blobServices/default/containers/tfstate"
}

resource "azurerm_user_assigned_identity" "github" {
  name                = "id-${var.prefix}-github-plan"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# GitHub's subject format includes the numeric owner and repo IDs, so a deleted-and-recreated repo
# with the same name cannot reuse this trust. Scheduled + manual runs on main only.
resource "azurerm_federated_identity_credential" "github_main" {
  name                      = "github-main"
  user_assigned_identity_id = azurerm_user_assigned_identity.github.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_owner}@${var.github_owner_id}/${var.github_repo_name}@${var.github_repo_id}:ref:refs/heads/main"
}

# Read the infrastructure this layer manages, and the state account (to see the role assignments there)
resource "azurerm_role_assignment" "github_reader_persistent" {
  scope                = azurerm_resource_group.this.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

resource "azurerm_role_assignment" "github_reader_tfstate_rg" {
  scope                = data.azurerm_resource_group.tfstate.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

# Read the state file itself (data plane). The workflow plans with -lock=false, so no write is needed.
resource "azurerm_role_assignment" "github_state_reader" {
  scope                = local.tfstate_container_id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}
