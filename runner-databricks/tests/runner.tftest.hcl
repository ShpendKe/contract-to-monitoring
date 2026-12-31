# Runs without Azure: terraform test
mock_provider "azurerm" {}
mock_provider "databricks" {}

variables {
  subscription_id  = "00000000-0000-0000-0000-000000000000"
  databricks_host  = "https://adb-0000000000000000.0.azuredatabricks.net"
  dcr_id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.Insights/dataCollectionRules/dcr-contract"
  dcr_immutable_id = "dcr-00000000000000000000000000000000"
  endpoint         = "https://example.switzerlandnorth-1.ingest.monitor.azure.com"
  contracts_path   = "/Volumes/main/monitoring/contracts"
  catalog          = "main"
}

run "the_job_gets_every_notebook_parameter" {
  command = plan
  assert {
    condition = (
      toset(keys(databricks_job.runner.task[0].notebook_task[0].base_parameters)) ==
      toset([for m in regexall("widgets\\.text\\(\"([a-z_]+)\"", file("../runner/notebook_databricks.py")) : m[0]])
    )
    error_message = "A parameter of the notebook is missing in the job."
  }
  assert {
    condition     = azurerm_databricks_access_connector.runner.resource_group_name == "rg-hmdemo-abcde"
    error_message = "The identity belongs next to the data collection rule."
  }
  assert {
    condition     = databricks_job.runner.schedule[0].pause_status == "UNPAUSED"
    error_message = "The runner must run every hour."
  }
}
