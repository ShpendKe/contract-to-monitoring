terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.30"
    }
    # azurerm has no resource for health models, so this uses azapi
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.14" # older versions do not know the GA API of health models
    }
  }
}

provider "azurerm" {
  subscription_id = var.subscription_id
  features {}
}

provider "azapi" {
  subscription_id = var.subscription_id
}
