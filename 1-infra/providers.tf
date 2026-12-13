terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Optional: keep state in Azure Storage instead of locally (recommended,
  # the state contains every VM password). If you enable this, change
  # infra_state_path in 2-config / 3-internet / 4-access to use the azurerm backend too.
  # backend "azurerm" {
  #   resource_group_name  = "rg-ctf-tfstate"
  #   storage_account_name = "ctftfstate12345"
  #   container_name       = "tfstate"
  #   key                  = "1-infra.tfstate"
  # }
}

# Subscription is taken from ARM_SUBSCRIPTION_ID (see README).
provider "azurerm" {
  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}
