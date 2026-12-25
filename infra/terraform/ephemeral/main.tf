data "azurerm_client_config" "current" {}

data "terraform_remote_state" "persistent" {
  backend = "azurerm"
  config = {
    resource_group_name  = "rg-portfolio-tfstate"
    storage_account_name = "stved2278tf8842"
    container_name       = "tfstate"
    key                  = "aks-sre-platform/persistent.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  p = data.terraform_remote_state.persistent.outputs
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${var.prefix}-cluster"
  location = local.p.location
  tags     = var.tags
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = var.prefix
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.prefix
  sku_tier            = "Free" # no control-plane charge

  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  oidc_issuer_enabled       = true # needed for Workload Identity
  workload_identity_enabled = true

  # Entra ID sign-in + Azure RBAC; no static admin kubeconfig
  local_account_disabled = true
  azure_active_directory_role_based_access_control {
    tenant_id          = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled = true
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [local.p.control_plane_identity_id]
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = var.system_vm_size
    node_count                   = 1
    os_disk_type                 = "Ephemeral" # no paid OS disk
    os_disk_size_gb              = 64
    vnet_subnet_id               = local.p.aks_subnet_id
    only_critical_addons_enabled = true # keeps app pods off the system node
    temporary_name_for_rotation  = "systemtmp"
    upgrade_settings {
      max_surge = "1"
    }
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = "192.168.0.0/16"
    service_cidr        = "10.0.0.0/16"
    dns_service_ip      = "10.0.0.10"
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
  }

  tags = var.tags
}

resource "azurerm_kubernetes_cluster_node_pool" "user" {
  name                        = "apps"
  kubernetes_cluster_id       = azurerm_kubernetes_cluster.this.id
  mode                        = "User"
  vm_size                     = var.user_vm_size
  node_count                  = 1
  os_disk_type                = "Ephemeral"
  os_disk_size_gb             = 128
  vnet_subnet_id              = local.p.aks_subnet_id
  node_labels                 = { workload = "apps" }
  temporary_name_for_rotation = "appstmp"
  upgrade_settings {
    max_surge = "1"
  }
  tags = var.tags
}

# Lets your own login administer the cluster through Azure RBAC
resource "azurerm_role_assignment" "me_cluster_admin" {
  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = data.azurerm_client_config.current.object_id
}

# Optional model-serving pool (Project 2: llm-platform-k8s). Tainted so only LLM workloads land here.
resource "azurerm_kubernetes_cluster_node_pool" "llm" {
  count                       = var.enable_llm_pool ? 1 : 0
  name                        = "llm"
  kubernetes_cluster_id       = azurerm_kubernetes_cluster.this.id
  mode                        = "User"
  vm_size                     = var.llm_vm_size
  node_count                  = 1
  os_disk_type                = "Ephemeral"
  os_disk_size_gb             = 128
  vnet_subnet_id              = local.p.aks_subnet_id
  node_labels                 = { workload = "llm" }
  node_taints                 = ["workload=llm:NoSchedule"]
  temporary_name_for_rotation = "llmtmp"
  upgrade_settings {
    max_surge = "1"
  }
  tags = var.tags
}

# Workload Identity for Grafana: read Azure Monitor metrics with no stored secret.
# The pod's Kubernetes service-account token is exchanged for an Entra ID token through this
# federated credential. Everything here lives and dies with the cluster resource group (no cost).
resource "azurerm_user_assigned_identity" "grafana" {
  name                = "id-${var.prefix}-grafana"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "grafana" {
  name                      = "grafana"
  user_assigned_identity_id = azurerm_user_assigned_identity.grafana.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject                   = "system:serviceaccount:observability:kps-grafana"
}

# Read-only, and only on the cluster's own resource group
resource "azurerm_role_assignment" "grafana_monitoring_reader" {
  scope                = azurerm_resource_group.this.id
  role_definition_name = "Monitoring Reader"
  principal_id         = azurerm_user_assigned_identity.grafana.principal_id
}
