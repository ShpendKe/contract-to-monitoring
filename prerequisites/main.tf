# ---------------------------------------------------------------------------
# What the platform stack expects to find: one resource group with a Log
# Analytics workspace, a data collection endpoint, a storage account, a Key
# Vault and an Event Hubs namespace. platform/ finds them by name.
#
# Use this only if you do not have the demo of part 3a. In real life, these
# resources already exist and belong to the platform team.
# ---------------------------------------------------------------------------
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.30" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "azurerm" {
  subscription_id = var.subscription_id
  features {}
}

variable "subscription_id" { type = string }

variable "location" {
  type    = string
  default = "switzerlandnorth"
}

data "azurerm_client_config" "me" {}

resource "random_string" "suffix" {
  length  = 5
  special = false
  upper   = false
}

locals {
  base = "contracts-${random_string.suffix.result}"
}

resource "azurerm_resource_group" "demo" {
  name     = "rg-${local.base}"
  location = var.location
}

resource "azurerm_log_analytics_workspace" "demo" {
  name                = "log-${local.base}-dq"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

resource "azurerm_monitor_data_collection_endpoint" "demo" {
  name                = "dce-${local.base}-dq"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_storage_account" "lake" {
  name                     = "st${replace(local.base, "-", "")}"
  location                 = azurerm_resource_group.demo.location
  resource_group_name      = azurerm_resource_group.demo.name
  account_tier             = "Standard"
  account_replication_type = "LRS" # a demo, not a recommendation
  is_hns_enabled           = true
}

resource "azurerm_key_vault" "demo" {
  name                       = "kv-${local.base}"
  location                   = azurerm_resource_group.demo.location
  resource_group_name        = azurerm_resource_group.demo.name
  tenant_id                  = data.azurerm_client_config.me.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
}

resource "azurerm_eventhub_namespace" "demo" {
  name                = "evhns-${local.base}"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  sku                 = "Basic" # billed per hour, also without events
  capacity            = 1
}

output "resource_group_name" {
  value = azurerm_resource_group.demo.name
}

output "dq_ingestion_endpoint" {
  description = "Where the runner sends its results."
  value       = azurerm_monitor_data_collection_endpoint.demo.logs_ingestion_endpoint
}

output "storage_account_id" {
  description = "For the contracts and the Terraform states of the products."
  value       = azurerm_storage_account.lake.id
}
