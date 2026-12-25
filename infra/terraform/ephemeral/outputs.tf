output "cluster_name" { value = azurerm_kubernetes_cluster.this.name }
output "resource_group_name" { value = azurerm_resource_group.this.name }
output "node_resource_group" { value = azurerm_kubernetes_cluster.this.node_resource_group }
output "oidc_issuer_url" { value = azurerm_kubernetes_cluster.this.oidc_issuer_url }
output "grafana_identity_client_id" {
  value     = azurerm_user_assigned_identity.grafana.client_id
  sensitive = true # not a credential, but kept out of logs; read with -raw by grafana-azure-secret.sh
}
