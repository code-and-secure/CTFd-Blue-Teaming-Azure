terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}
}

# Reads what 1-infra created.
data "terraform_remote_state" "infra" {
  backend = "local"
  config = {
    path = var.infra_state_path
  }
  # If 1-infra uses the azurerm backend instead:
  # backend = "azurerm"
  # config = {
  #   resource_group_name  = "rg-ctf-tfstate"
  #   storage_account_name = "ctftfstate12345"
  #   container_name       = "tfstate"
  #   key                  = "1-infra.tfstate"
  # }
}
