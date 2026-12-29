# Stands for the repo of the data product "sales-report". Only the contract differs
# between products. In a real repo, source points to a tagged version of the
# module in the platform repo.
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
variable "health_model_id" { type = string }
variable "log_analytics_workspace_id" { type = string }

module "monitoring" {
  source = "../../modules/data-product"

  contract_file              = "${path.module}/sales-report.odcs.yaml"
  health_model_id            = var.health_model_id
  log_analytics_workspace_id = var.log_analytics_workspace_id
  canvas_position            = { x = -300, y = 450 }
}

output "generated" {
  value = module.monitoring.generated
}
