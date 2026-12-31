# Runs without Azure: terraform init -backend=false && terraform test
mock_provider "azurerm" {}
mock_provider "azapi" {
  mock_data "azapi_resource" {
    defaults = { exists = true }
  }
}

variables {
  health_model_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.CloudHealth/healthmodels/hm-hmdemo-abcde-contracts"
  log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.OperationalInsights/workspaces/log-hmdemo-abcde-dq"
  contract_file              = "../examples/starter/orders.odcs.yaml"
}

run "repository_deploys_its_own_product" {
  command = plan
  variables { product = "orders" }
}

run "repository_cannot_deploy_another_product" {
  command = plan
  variables { product = "returns" }
  expect_failures = [terraform_data.owner_check]
}
