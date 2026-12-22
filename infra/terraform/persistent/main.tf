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
