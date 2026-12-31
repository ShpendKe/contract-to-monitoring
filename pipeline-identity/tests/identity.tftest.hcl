# Runs without Azure: terraform test
mock_provider "azurerm" {}
mock_provider "azapi" {}

run "only_the_template_may_sign_in" {
  command = plan
  variables {
    subscription_id            = "00000000-0000-0000-0000-000000000000"
    health_model_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.CloudHealth/healthmodels/hm-hmdemo-abcde-contracts"
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.OperationalInsights/workspaces/log-hmdemo-abcde-dq"
    state_storage_account_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.Storage/storageAccounts/sthmdemoabcde"
    github_owner               = "contoso"
    github_owner_id            = "123456"
  }
  assert {
    condition     = azurerm_role_assignment.workspace.scope == var.log_analytics_workspace_id
    error_message = "The template must be able to read the workspace."
  }
  assert {
    condition     = azapi_resource.github.body.properties.claimsMatchingExpression.value == "claims['sub'] matches 'repo:contoso*' and claims['repository_owner_id'] eq '123456' and claims['job_workflow_ref'] eq 'contoso/contract-to-monitoring/.github/workflows/deploy-contract.yml@refs/heads/main'"
    error_message = "The credential must name the owner and the template on main."
  }
}
