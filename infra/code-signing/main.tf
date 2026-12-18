# SECOTRON code signing: one Azure Artifact Signing account (formerly Trusted Signing) shared by
# every enrolled SECOTRON repository, plus a secretless Entra app that GitHub Actions logs in to
# with OIDC. Each enrolled repo gets one federated credential bound to its `release-signing`
# environment, so only jobs running in that (branch/tag-protected) environment can sign.

data "azurerm_client_config" "current" {}

locals {
  tags = {
    owner      = "SECOTRON"
    purpose    = "code-signing"
    managed-by = "opentofu"
    source     = "github.com/SECOTRON/.github/infra/code-signing"
  }
  identity_verifiers = length(var.identity_verifiers) > 0 ? toset(var.identity_verifiers) : toset([data.azurerm_client_config.current.object_id])
}

resource "azurerm_resource_group" "signing" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags
}

resource "azurerm_trusted_signing_account" "this" {
  name                = var.account_name
  resource_group_name = azurerm_resource_group.signing.name
  location            = azurerm_resource_group.signing.location
  sku_name            = var.sku_name
  tags                = local.tags
}

# Deleting the account deletes every certificate profile and stops all signing (the identity
# validation itself is subscription-scoped and survives). Remove this lock deliberately first.
resource "azurerm_management_lock" "account" {
  name       = "do-not-delete"
  scope      = azurerm_trusted_signing_account.this.id
  lock_level = "CanNotDelete"
  notes      = "SECOTRON release signing: deleting the account deletes its certificate profiles."
}

# Owner(s) who perform identity validation in the portal.
resource "azurerm_role_assignment" "identity_verifier" {
  for_each             = local.identity_verifiers
  scope                = azurerm_trusted_signing_account.this.id
  role_definition_name = "Artifact Signing Identity Verifier"
  principal_id         = each.value
}

# --- GitHub Actions identity (OIDC, no secrets) ---------------------------------------------

resource "azuread_application" "github" {
  display_name     = var.app_display_name
  sign_in_audience = "AzureADMyOrg"
  owners           = [data.azurerm_client_config.current.object_id]
  notes            = "Federated (OIDC) identity for SECOTRON GitHub release signing. Managed by OpenTofu in SECOTRON/.github; never add client secrets."
}

resource "azuread_service_principal" "github" {
  client_id = azuread_application.github.client_id
  owners    = [data.azurerm_client_config.current.object_id]
  notes     = "Signs SECOTRON release files with Azure Artifact Signing."
}

resource "azuread_application_federated_identity_credential" "repo" {
  for_each       = var.enrolled_repos
  application_id = azuread_application.github.id
  display_name   = substr(replace(lower(each.key), "/[^a-z0-9-]/", "-"), 0, 120)
  description    = "GitHub ${each.key}, environment ${each.value.environment}"
  issuer         = "https://token.actions.githubusercontent.com"
  audiences      = ["api://AzureADTokenExchange"]
  subject        = "${each.value.subject_prefix}:environment:${each.value.environment}"
}

# Signer on the certificate profile only (not the account): the identity can sign with this
# profile and do nothing else. Created once finish-setup.sh has made the profile.
resource "azurerm_role_assignment" "signer" {
  count                = var.certificate_profile_name == null ? 0 : 1
  scope                = "${azurerm_trusted_signing_account.this.id}/certificateProfiles/${var.certificate_profile_name}"
  role_definition_name = "Artifact Signing Certificate Profile Signer"
  principal_id         = azuread_service_principal.github.object_id
  principal_type       = "ServicePrincipal"
}
