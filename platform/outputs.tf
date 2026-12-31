output "health_model_id" {
  description = "Input for every data product."
  value       = azapi_resource.health_model.id
}

output "log_analytics_workspace_id" {
  description = "Input for every data product."
  value       = local.workspace_id
}

output "dcr_immutable_id" {
  description = "Where the runner sends its results."
  value       = azurerm_monitor_data_collection_rule.results.immutable_id
}

output "dcr_id" {
  description = "The runner needs a role on it."
  value       = azurerm_monitor_data_collection_rule.results.id
}
