# Runs without Azure: terraform test
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = { tenant_id = "00000000-0000-0000-0000-000000000000" }
  }
}
mock_provider "random" {
  mock_resource "random_string" {
    defaults = { result = "abcde" }
  }
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
}

# platform/ builds these names from the resource group. They have to match.
run "names_that_the_platform_expects" {
  assert {
    condition     = output.resource_group_name == "rg-contracts-abcde"
    error_message = "The platform needs a resource group that starts with rg-."
  }
  assert {
    condition = [
      azurerm_log_analytics_workspace.demo.name, azurerm_monitor_data_collection_endpoint.demo.name,
      azurerm_storage_account.lake.name, azurerm_key_vault.demo.name, azurerm_eventhub_namespace.demo.name,
    ] == ["log-contracts-abcde-dq", "dce-contracts-abcde-dq", "stcontractsabcde", "kv-contracts-abcde", "evhns-contracts-abcde"]
    error_message = "platform/main.tf looks for these names."
  }
}
