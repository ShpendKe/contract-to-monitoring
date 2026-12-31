# The place between the pipelines and the runner: one container for all contracts,
# with one folder per platform. Pipelines write to it, the runner only reads.
# The platform team applies this once.
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm    = { source = "hashicorp/azurerm", version = "~> 4.30" }
    databricks = { source = "databricks/databricks", version = "~> 1.99" }
  }
}

provider "azurerm" {
  subscription_id     = var.subscription_id
  storage_use_azuread = true
  features {}
}

provider "databricks" {
  host      = var.databricks_host
  auth_type = "azure-cli" # never a profile from ~/.databrickscfg
}

variable "subscription_id" { type = string }

variable "databricks_host" {
  description = "https://adb-<id>.<n>.azuredatabricks.net"
  type        = string
}

variable "storage_account_id" {
  description = "Storage account with hierarchical namespace. Unity Catalog and Fabric need it."
  type        = string
}

variable "writer_principal_id" {
  description = "Principal of the pipeline template: terraform -chdir=pipeline-identity output -raw principal_id"
  type        = string
}

variable "user_object_id" {
  description = "Optional: your own object ID, to upload the contracts of the demo by hand."
  type        = string
  default     = null
}

variable "runner" {
  description = "Who runs the notebook on Azure Databricks: a user name, a group or an application ID."
  type        = string
}

variable "catalog" { type = string }

variable "schema" {
  type    = string
  default = "monitoring"
}

variable "location" {
  type    = string
  default = "switzerlandnorth"
}

locals {
  account   = provider::azurerm::parse_resource_id(var.storage_account_id)
  container = "contracts"
  url       = "abfss://${local.container}@${local.account.resource_name}.dfs.core.windows.net/databricks"
}

# --- The container ---------------------------------------------------------------

resource "azurerm_storage_container" "contracts" {
  name               = local.container
  storage_account_id = var.storage_account_id
}

# Only the pipeline template writes. It checks that a repository hands in its own contract.
resource "azurerm_role_assignment" "writer" {
  scope                = azurerm_storage_container.contracts.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.writer_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "user" {
  count                = var.user_object_id == null ? 0 : 1
  scope                = azurerm_storage_container.contracts.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.user_object_id
  principal_type       = "User"
}

# --- Azure Databricks: an external volume ------------------------------------------

# An identity of its own, so that Unity Catalog can read this container and nothing else
resource "azurerm_databricks_access_connector" "contracts" {
  name                = "dbac-contracts"
  resource_group_name = local.account.resource_group_name
  location            = var.location
  identity { type = "SystemAssigned" }
}

resource "azurerm_role_assignment" "databricks" {
  scope                = azurerm_storage_container.contracts.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_databricks_access_connector.contracts.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

# Unity Catalog asks the account for a short-lived key. This role allows that and gives
# no access to data. Without it, the volume exists, but nobody can read a file in it.
resource "azurerm_role_assignment" "databricks_key" {
  scope                = var.storage_account_id
  role_definition_name = "Storage Blob Delegator"
  principal_id         = azurerm_databricks_access_connector.contracts.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "databricks_storage_credential" "contracts" {
  name      = "contracts"
  read_only = true
  azure_managed_identity {
    access_connector_id = azurerm_databricks_access_connector.contracts.id
  }
  skip_validation = true # a new role assignment takes a few minutes to work
}

resource "databricks_external_location" "contracts" {
  name            = "contracts"
  url             = local.url
  credential_name = databricks_storage_credential.contracts.name
  read_only       = true
  skip_validation = true

  depends_on = [azurerm_role_assignment.databricks, azurerm_role_assignment.databricks_key]
}

resource "databricks_schema" "monitoring" {
  catalog_name = var.catalog
  name         = var.schema
}

resource "databricks_volume" "contracts" {
  catalog_name     = var.catalog
  schema_name      = databricks_schema.monitoring.name
  name             = "contracts"
  volume_type      = "EXTERNAL"
  storage_location = databricks_external_location.contracts.url
}

# The runner also needs USE CATALOG on the catalog.
resource "databricks_grant" "schema" {
  schema     = databricks_schema.monitoring.id
  principal  = var.runner
  privileges = ["USE_SCHEMA"]
}

resource "databricks_grant" "runner" {
  volume     = databricks_volume.contracts.id
  principal  = var.runner
  privileges = ["READ_VOLUME"]
}

output "contracts_path" {
  description = "Parameter contracts of the notebook on Azure Databricks"
  value       = "/Volumes/${var.catalog}/${var.schema}/${databricks_volume.contracts.name}"
}
