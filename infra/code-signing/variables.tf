variable "location" {
  description = "Azure region of the Artifact Signing account. Its endpoint must match (westeurope -> https://weu.codesigning.azure.net/)."
  type        = string
  default     = "westeurope"
}

variable "resource_group_name" {
  description = "Resource group for the signing account."
  type        = string
  default     = "rg-secotron-codesigning"
}

variable "account_name" {
  description = "Artifact Signing account name (globally unique, 3-24 chars, letters, digits, hyphens)."
  type        = string
  default     = "secotron-signing"
}

variable "sku_name" {
  description = "Basic (5,000 signatures/month, 1 public-trust profile) or Premium (100,000, 10 profiles)."
  type        = string
  default     = "Basic"
  validation {
    condition     = contains(["Basic", "Premium"], var.sku_name)
    error_message = "sku_name must be Basic or Premium."
  }
}

variable "app_display_name" {
  description = "Entra app registration that GitHub Actions federates into (no secrets, OIDC only)."
  type        = string
  default     = "secotron-code-signing-github"
}

variable "certificate_profile_name" {
  description = "Certificate profile created by scripts/finish-setup.sh after identity validation. Null until then; the Signer role is only assigned once it is set."
  type        = string
  default     = null
}

variable "enrolled_repos" {
  description = <<-EOT
    GitHub repositories allowed to sign, keyed by owner/name. subject_prefix is the repo's OIDC
    sub prefix (gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix;
    the immutable form repo:OWNER@ID/NAME@ID). Managed by scripts/enroll-repo.sh.
  EOT
  type = map(object({
    subject_prefix = string
    environment    = optional(string, "release-signing")
  }))
  default = {}
  validation {
    condition     = length(var.enrolled_repos) <= 20
    error_message = "An Entra application holds at most 20 federated credentials; add a second app or switch to flexible federated credentials."
  }
}

variable "identity_verifiers" {
  description = "Entra object IDs that get the Identity Verifier role (portal identity validation). Empty = whoever runs tofu apply."
  type        = list(string)
  default     = []
}
