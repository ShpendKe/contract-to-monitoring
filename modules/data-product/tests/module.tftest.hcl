# Runs without Azure: terraform test
mock_provider "azurerm" {}
mock_provider "azapi" {
  mock_data "azapi_resource" {
    defaults = { exists = true }
  }
}

variables {
  health_model_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.CloudHealth/healthmodels/hm-hmdemo-abcde-contracts"
  log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hmdemo-abcde/providers/Microsoft.OperationalInsights/workspaces/log-hmdemo-abcde-dq"
  contract_file              = "../../products/sales-report/sales-report.odcs.yaml"
}

run "sales_report" {
  command = plan

  assert {
    condition     = toset(keys(azapi_resource.relationship)) == toset(["platform-to-sales-report", "sales-report-to-data-lake", "sales-report-to-key-vault"])
    error_message = "One platform link and two dependencies expected."
  }
  assert {
    condition     = output.generated.signals == { content = ["sales_daily_volume_plausible"], operation = ["sales_daily_late", "sales_daily_very_late"] }
    error_message = "The dimension timeliness decides which signal a rule belongs to."
  }
  assert {
    condition     = azapi_resource.product.body.properties.impact == "Standard"
    error_message = "Terraform only notices a change to the impact if the module sets it."
  }
  assert {
    condition     = length(azurerm_monitor_action_group.owner) == 0
    error_message = "No alert unless it is turned on."
  }
}

run "returns_can_depend_on_another_product" {
  command = plan

  variables {
    contract_file   = "../../examples/returns/returns.odcs.yaml"
    canvas_position = { x = -600, y = 300 }
  }
  assert {
    condition     = contains(keys(azapi_resource.relationship), "returns-to-sales-report")
    error_message = "Another data product is a dependency like any other."
  }
  assert {
    condition     = azapi_resource.product.body.properties.canvasPosition.x == -600
    error_message = "The position reaches the entity."
  }
}

run "alert_goes_to_the_owner" {
  command = plan

  variables {
    enable_alerts = true
  }
  assert {
    condition     = azurerm_monitor_action_group.owner[0].email_receiver[0].email_address == "sales-data-owners@example.com"
    error_message = "The owner comes from the contract."
  }
}

run "unknown_dependency_stops_the_plan" {
  command = plan

  override_data {
    target = data.azapi_resource.dependency["data-lake"]
    values = { exists = false }
  }
  expect_failures = [azapi_resource.product]
}

# Shipments and deliveries share one event hub.
run "shipments_count_their_own_events" {
  command = plan

  variables {
    contract_file = "../../examples/ingestion/shipments.odcs.yaml"
  }
  assert {
    condition     = strcontains(azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[1].queryText, "Properties.product) == \"shipments\"")
    error_message = "The query must filter on this product."
  }
  assert {
    condition     = azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[1].evaluationRules.degradedRule.threshold == 400
    error_message = "The limit comes from the contract."
  }
}

run "shipments_are_checked_up_to_the_api" {
  command = plan

  variables {
    contract_file = "../../examples/ingestion/shipments.odcs.yaml"
  }
  assert {
    condition     = [for s in azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals : s.name] == ["content", "ingestion", "serving"]
    error_message = "Expected one signal for the table, one for the start and one for the end of the chain."
  }
  assert {
    condition     = azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[2].evaluationRules.unhealthyRule.threshold == 95 && strcontains(azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[2].queryText, "AppRequests")
    error_message = "The limit comes from the contract, the query from serving/."
  }
}

run "deliveries_have_their_own_limit" {
  command = plan

  variables {
    contract_file = "../../examples/ingestion/deliveries.odcs.yaml"
  }
  assert {
    condition     = strcontains(azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[1].queryText, "Properties.product) == \"deliveries\"")
    error_message = "The query must filter on this product."
  }
  assert {
    condition     = azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[1].evaluationRules.degradedRule.threshold == 50
    error_message = "The limit comes from the contract."
  }
}

run "data_factory_reads_the_activity_log" {
  command = plan

  variables {
    contract_file = "../../examples/ingestion/prices.odcs.yaml"
  }
  assert {
    condition     = strcontains(azapi_resource.product.body.properties.signalGroups.azureLogAnalytics.signals[1].queryText, "ADFActivityRun")
    error_message = "Data Factory products must read the activity log."
  }
}

run "starter_contract" {
  command = plan

  variables {
    contract_file = "../../examples/starter/orders.odcs.yaml"
  }
  assert {
    condition     = length(output.generated.signals.content) == 1 && length(output.generated.signals.operation) == 2
    error_message = "One rule for the volume and two for late data expected."
  }
}
