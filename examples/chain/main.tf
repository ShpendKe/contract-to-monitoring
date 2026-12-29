# The whole chain for one product: event hub -> consumer -> table -> API.
# Uses the contract examples/ingestion/shipments.odcs.yaml with ingestion and serving.
#
# Application Insights and the event hub belong to the demo, not to the generator.
# In real life, the platform team and the API team own them.
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.30" }
    azapi   = { source = "Azure/azapi", version = "~> 2.14" }
  }
}

provider "azurerm" {
  subscription_id = var.subscription_id
  features {}
}

provider "azapi" {
  subscription_id = var.subscription_id
}

variable "subscription_id" { type = string }
variable "resource_group_name" { type = string }
variable "health_model_id" { type = string }
variable "log_analytics_workspace_id" { type = string }

variable "location" {
  type    = string
  default = "switzerlandnorth"
}

data "azurerm_client_config" "me" {}

locals {
  base         = trimprefix(var.resource_group_name, "rg-")
  namespace_id = "/subscriptions/${var.subscription_id}/resourceGroups/${var.resource_group_name}/providers/Microsoft.EventHub/namespaces/evhns-${local.base}"
}

# Same workspace as the health model queries, so AppMetrics and AppRequests are there.
resource "azurerm_application_insights" "demo" {
  name                = "appi-${local.base}-chain"
  location            = var.location
  resource_group_name = var.resource_group_name
  workspace_id        = var.log_analytics_workspace_id
  application_type    = "web"
}

resource "azurerm_eventhub" "warehouse" {
  name              = "warehouse-events"
  namespace_id      = local.namespace_id
  partition_count   = 1
  message_retention = 1
}

# chain_demo.py runs with your own login.
resource "azurerm_role_assignment" "me" {
  for_each = toset(["Azure Event Hubs Data Sender", "Azure Event Hubs Data Receiver"])

  scope                = azurerm_eventhub.warehouse.id
  role_definition_name = each.key
  principal_id         = data.azurerm_client_config.me.object_id
}

module "monitoring" {
  source = "../../modules/data-product"

  contract_file              = "${path.module}/../ingestion/shipments.odcs.yaml"
  health_model_id            = var.health_model_id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  canvas_position            = { x = 450, y = 450 }
}

output "connection_string" {
  value     = azurerm_application_insights.demo.connection_string
  sensitive = true
}

output "event_hub_namespace" {
  value = "evhns-${local.base}.servicebus.windows.net"
}

output "generated" {
  value = module.monitoring.generated
}
