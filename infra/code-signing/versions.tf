terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }

  # Shared SECOTRON state store, created once by scripts/bootstrap-state.sh. Entra ID auth only
  # (shared keys are disabled on the account). Subscription comes from ARM_SUBSCRIPTION_ID.
  backend "azurerm" {
    resource_group_name  = "rg-secotron-tfstate"
    storage_account_name = "stsecotrontfstate"
    container_name       = "tfstate"
    key                  = "secotron/code-signing.tfstate"
    use_azuread_auth     = true
  }
}

# Auth: Azure CLI locally (az login as a subscription Owner who can create Entra apps).
# Subscription and tenant come from ARM_SUBSCRIPTION_ID / the az CLI context, never from git.
provider "azurerm" {
  features {}
}

provider "azuread" {}
