# The only Terraform code that runs with the identity of the platform team.
# A product repository hands in its contract, never its own Terraform code.
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.30" }
    azapi   = { source = "Azure/azapi", version = "~> 2.14" }
  }

  # One state per product. The workflow sets the key to the repository name.
  backend "azurerm" {}
}

provider "azurerm" {
  resource_provider_registrations = "none" # the identity has no rights on the subscription
  features {}
}

provider "azapi" {
  skip_provider_registration = true
}

variable "product" {
  description = "Name of the calling repository."
  type        = string
}

variable "contract_file" { type = string }
variable "health_model_id" { type = string }
variable "log_analytics_workspace_id" { type = string }

# Without this check, a repository could overwrite the entity of another product.
# A failed precondition stops the whole plan.
resource "terraform_data" "owner_check" {
  lifecycle {
    precondition {
      condition     = yamldecode(file(var.contract_file)).name == var.product
      error_message = "The name in the contract must be the name of the repository (${var.product})."
    }
  }
}

module "monitoring" {
  source = "../modules/data-product"

  contract_file              = var.contract_file
  health_model_id            = var.health_model_id
  log_analytics_workspace_id = var.log_analytics_workspace_id
}
