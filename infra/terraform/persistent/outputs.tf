output "location" { value = azurerm_resource_group.this.location }
output "aks_subnet_id" { value = azurerm_subnet.aks.id }
output "control_plane_identity_id" { value = azurerm_user_assigned_identity.aks_control_plane.id }
output "github_plan_client_id" {
  value     = azurerm_user_assigned_identity.github.client_id
  sensitive = true # set as a GitHub repository variable by scripts/github-oidc-setup.sh, not committed
}
