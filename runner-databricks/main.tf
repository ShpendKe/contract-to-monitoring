# The runner on Azure Databricks as code: its files, its identity and an hourly job.
# The platform team applies this once, and again when the code in runner/ changes.
# The job runs as the login that applies this stack.
terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm    = { source = "hashicorp/azurerm", version = "~> 4.30" }
    databricks = { source = "databricks/databricks", version = "~> 1.99" }
  }
}

provider "azurerm" {
  subscription_id = var.subscription_id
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

variable "dcr_id" {
  description = "terraform -chdir=platform output -raw dcr_id"
  type        = string
}

variable "dcr_immutable_id" {
  description = "terraform -chdir=platform output -raw dcr_immutable_id"
  type        = string
}

variable "endpoint" {
  description = "terraform -chdir=prerequisites output -raw dq_ingestion_endpoint"
  type        = string
}

variable "contracts_path" {
  description = "terraform -chdir=contract-store output -raw contracts_path"
  type        = string
}

variable "catalog" { type = string }

variable "location" {
  type    = string
  default = "switzerlandnorth"
}

variable "paused" {
  description = "Create the job without starting its schedule. Every run costs serverless compute."
  type        = bool
  default     = false
}

locals {
  folder = "/Workspace/Shared/contract-runner"
}

# --- The identity that sends the results -------------------------------------------

resource "azurerm_databricks_access_connector" "runner" {
  name                = "dbac-contract-runner"
  resource_group_name = split("/", var.dcr_id)[4]
  location            = var.location
  identity { type = "SystemAssigned" }
}

resource "azurerm_role_assignment" "runner" {
  scope                = var.dcr_id
  role_definition_name = "Monitoring Metrics Publisher"
  principal_id         = azurerm_databricks_access_connector.runner.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "databricks_credential" "runner" {
  name    = "contract-runner"
  purpose = "SERVICE"
  azure_managed_identity {
    access_connector_id = azurerm_databricks_access_connector.runner.id
  }
}

# --- The code and the schedule -----------------------------------------------------

resource "databricks_workspace_file" "runner" {
  source = "${path.module}/../runner/contract_runner.py"
  path   = "${local.folder}/contract_runner.py"
}

resource "databricks_notebook" "runner" {
  source = "${path.module}/../runner/notebook_databricks.py"
  path   = "${local.folder}/notebook_databricks"
}

resource "databricks_job" "runner" {
  name                = "contract-runner"
  max_concurrent_runs = 1

  schedule {
    quartz_cron_expression = "0 0 * * * ?" # every hour
    timezone_id            = "UTC"
    pause_status           = var.paused ? "PAUSED" : "UNPAUSED"
  }

  # No cluster here: the notebook runs on serverless compute.
  task {
    task_key = "check-contracts"
    notebook_task {
      notebook_path = databricks_notebook.runner.path
      base_parameters = {
        contracts          = var.contracts_path
        catalog            = var.catalog
        endpoint           = var.endpoint
        dcr_immutable_id   = var.dcr_immutable_id
        service_credential = databricks_credential.runner.name
      }
    }
  }

  depends_on = [databricks_workspace_file.runner, azurerm_role_assignment.runner]
}

output "job_id" {
  description = "Start it once by hand: databricks jobs run-now <job_id>"
  value       = databricks_job.runner.id
}
