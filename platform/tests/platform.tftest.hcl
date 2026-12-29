# Runs without Azure: terraform test
mock_provider "azurerm" {}
mock_provider "azapi" {}

variables {
  subscription_id     = "00000000-0000-0000-0000-000000000000"
  resource_group_name = "rg-hmdemo-abcde"
}

run "shared_resources_only" {
  command = plan

  assert {
    condition     = toset(keys(azapi_resource.shared)) == toset(["data-lake", "key-vault", "event-hubs"])
    error_message = "Every shared resource becomes one entity."
  }
}
