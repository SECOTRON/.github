# Not secret, but kept out of git; scripts/enroll-repo.sh copies them into each repo's
# release-signing environment as variables.

output "azure_signing_client_id" {
  value = azuread_application.github.client_id
}

output "azure_tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "azure_subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "artifact_signing_endpoint" {
  value = azurerm_trusted_signing_account.this.account_uri
}

output "artifact_signing_account" {
  value = azurerm_trusted_signing_account.this.name
}

output "artifact_signing_account_id" {
  value = azurerm_trusted_signing_account.this.id
}

output "artifact_signing_profile" {
  value = var.certificate_profile_name
}

output "enrolled_repos" {
  value = { for k, v in var.enrolled_repos : k => "${v.subject_prefix}:environment:${v.environment}" }
}
