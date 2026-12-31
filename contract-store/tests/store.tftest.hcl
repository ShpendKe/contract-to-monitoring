# Runs without Azure: terraform test
mock_provider "azurerm" {}
mock_provider "databricks" {}

variables {
  subscription_id     = "00000000-0000-0000-0000-000000000000"
  databricks_host     = "https://adb-0000000000000000.0.azuredatabricks.net"
  storage_account_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.Storage/storageAccounts/stcontractsabcde"
  writer_principal_id = "00000000-0000-0000-0000-000000000000"
  runner              = "runner@example.com"
  catalog             = "main"
}

run "databricks_only_reads_its_folder" {
  command = plan
  assert {
    condition     = databricks_volume.contracts.storage_location == "abfss://contracts@stcontractsabcde.dfs.core.windows.net/databricks"
    error_message = "The volume must point to the folder of the platform."
  }
  assert {
    condition     = azurerm_role_assignment.databricks.role_definition_name == "Storage Blob Data Reader" && databricks_external_location.contracts.read_only
    error_message = "Unity Catalog must not write contracts."
  }
  assert {
    condition     = output.contracts_path == "/Volumes/main/monitoring/contracts"
    error_message = "This is the path for the notebook."
  }
}
