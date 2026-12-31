# The identity of the pipeline template. GitHub proves which workflow file is
# running (claim job_workflow_ref), so only the template on main can sign in.
# Flexible federated identity credentials are in preview (December 2026).
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.30" }
    azapi   = { source = "Azure/azapi", version = "~> 2.14" }
  }
}

provider "azurerm" {
  subscription_id     = var.subscription_id
  storage_use_azuread = true
  features {}
}

provider "azapi" {
  subscription_id = var.subscription_id
}

variable "subscription_id" { type = string }
variable "health_model_id" { type = string }
variable "log_analytics_workspace_id" { type = string }

variable "location" {
  type    = string
  default = "switzerlandnorth"
}

variable "state_storage_account_id" {
  description = "Storage account for the Terraform states of the products."
  type        = string
}

variable "github_owner" { type = string }

variable "github_owner_id" {
  description = "Numeric ID of the owner: https://api.github.com/users/<owner>"
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.github_owner_id))
    error_message = "The owner ID is a number."
  }
}

variable "template" {
  description = "Workflow file that may sign in, with its branch."
  type        = string
  default     = "contract-to-monitoring/.github/workflows/deploy-contract.yml@refs/heads/main"
}

resource "azurerm_user_assigned_identity" "template" {
  name                = "id-contract-template"
  location            = var.location
  resource_group_name = split("/", var.health_model_id)[4]
}

resource "azapi_resource" "github" {
  type      = "Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2025-01-31-preview"
  name      = "deploy-contract-template"
  parent_id = azurerm_user_assigned_identity.template.id

  body = {
    properties = {
      issuer    = "https://token.actions.githubusercontent.com"
      audiences = ["api://AzureADTokenExchange"]
      claimsMatchingExpression = {
        languageVersion = 1
        value = join(" and ", [
          "claims['sub'] matches 'repo:${var.github_owner}*'",
          "claims['repository_owner_id'] eq '${var.github_owner_id}'",
          "claims['job_workflow_ref'] eq '${var.github_owner}/${var.template}'",
        ])
      }
    }
  }

  schema_validation_enabled = false # preview API version
}

# Contributor on the health model only, not on the resource group
resource "azurerm_role_assignment" "health_model" {
  scope                = var.health_model_id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.template.principal_id
  principal_type       = "ServicePrincipal"
}

# Azure refuses an entity with log signals if its creator cannot read the workspace.
resource "azurerm_role_assignment" "workspace" {
  scope                = var.log_analytics_workspace_id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.template.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_storage_container" "states" {
  name               = "contract-states"
  storage_account_id = var.state_storage_account_id
}

resource "azurerm_role_assignment" "states" {
  scope                = azurerm_storage_container.states.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.template.principal_id
  principal_type       = "ServicePrincipal"
}

output "client_id" {
  value = azurerm_user_assigned_identity.template.client_id
}

# contract-store/ lets this identity write to the container with the contracts.
output "principal_id" {
  value = azurerm_user_assigned_identity.template.principal_id
}
