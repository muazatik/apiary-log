output "web_url" {
  value = "https://${azurerm_static_web_app.web.default_host_name}"
}

output "api_url" {
  value = "https://${azurerm_container_app.api.ingress[0].fqdn}"
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "resource_group" {
  value = azurerm_resource_group.main.name
}

output "static_web_app_name" {
  value = azurerm_static_web_app.web.name
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}

# ---- consumed by the AWS stack through terraform_remote_state ----
output "aws_federation_audience" {
  value = var.aws_federation_audience
}

output "api_identity_principal_id" {
  description = "Object ID of the API managed identity; becomes the `sub` the AWS role trusts."
  value       = azurerm_user_assigned_identity.api.principal_id
}

output "webhook_secret" {
  value     = random_password.webhook.result
  sensitive = true
}
