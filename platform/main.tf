# ---------------------------------------------------------------------------
# The platform repo (blog part 4): everything the data products share.
#
# It knows no product and reads no contract. Products add themselves with
# modules/data-product, each from its own repo and with its own state.
#
# This stack reads the resources of prerequisites/ (Log Analytics, endpoint,
# lake, vault, Event Hubs) and changes none of them.
# ---------------------------------------------------------------------------

locals {
  # --- The resources of prerequisites/, found by their names ---
  base         = trimprefix(var.resource_group_name, "rg-")
  group_id     = "/subscriptions/${var.subscription_id}/resourceGroups/${var.resource_group_name}"
  workspace_id = "${local.group_id}/providers/Microsoft.OperationalInsights/workspaces/log-${local.base}-dq"
  endpoint_id  = "${local.group_id}/providers/Microsoft.Insights/dataCollectionEndpoints/dce-${local.base}-dq"

  # --- The shared resources that products can name in dependsOn ---
  shared = {
    data-lake = {
      displayName  = "Data lake"
      resourceType = "Microsoft.Storage/storageAccounts"
      resourceName = "st${replace(local.base, "-", "")}"
      kind         = "StorageV2"
      position     = { x = -450, y = 600 }
      impact       = "Standard"
      metric = {
        name        = "Availability"
        aggregation = "Average"
        unit        = "Percent"
        operator    = "LessThan"
        degraded    = 99.9 # below 99.9 percent
        unhealthy   = 99   # below 99 percent
      }
    }
    key-vault = {
      displayName  = "Key Vault"
      resourceType = "Microsoft.KeyVault/vaults"
      resourceName = "kv-${local.base}"
      kind         = ""
      position     = { x = -150, y = 600 }
      impact       = "Limited" # consumers cache their secrets
      metric = {
        name        = "Availability"
        aggregation = "Average"
        unit        = "Percent"
        operator    = "LessThan"
        degraded    = 99.9 # below 99.9 percent
        unhealthy   = 99   # below 99 percent
      }
    }
    event-hubs = {
      displayName  = "Event Hubs"
      resourceType = "Microsoft.EventHub/namespaces"
      resourceName = "evhns-${local.base}"
      kind         = ""
      position     = { x = 150, y = 600 }
      impact       = "Standard"
      metric = {
        name        = "ServerErrors"
        aggregation = "Total"
        unit        = "Count"
        operator    = "GreaterThan"
        degraded    = 0 # any error
        unhealthy   = 5 # more than five in 15 minutes
      }
    }
  }
}

# --- Where the runner writes -------------------------------------------------

resource "azapi_resource" "result_table" {
  type      = "Microsoft.OperationalInsights/workspaces/tables@2022-10-01"
  name      = "ContractResult_CL"
  parent_id = local.workspace_id

  body = {
    properties = {
      schema = {
        name = "ContractResult_CL"
        columns = [
          { name = "TimeGenerated", type = "datetime" },
          { name = "Product", type = "string" },
          { name = "ContractVersion", type = "string" },
          { name = "RuleId", type = "string" },
          { name = "State", type = "string" },
          { name = "Details", type = "string" },
        ]
      }
      retentionInDays = 30
    }
  }
}

resource "azurerm_monitor_data_collection_rule" "results" {
  name                        = "dcr-${local.base}-contracts"
  location                    = var.location
  resource_group_name         = var.resource_group_name
  data_collection_endpoint_id = local.endpoint_id

  destinations {
    log_analytics {
      name                  = "law"
      workspace_resource_id = local.workspace_id
    }
  }

  data_flow {
    streams       = ["Custom-ContractResult_CL"]
    destinations  = ["law"]
    output_stream = "Custom-ContractResult_CL"
    transform_kql = "source"
  }

  stream_declaration {
    stream_name = "Custom-ContractResult_CL"

    dynamic "column" {
      for_each = {
        TimeGenerated   = "datetime"
        Product         = "string"
        ContractVersion = "string"
        RuleId          = "string"
        State           = "string"
        Details         = "string"
      }
      content {
        name = column.key
        type = column.value
      }
    }
  }

  depends_on = [azapi_resource.result_table]
}

resource "azurerm_role_assignment" "runner" {
  for_each = { for k, v in {
    databricks = var.databricks_identity_object_id
    fabric     = var.fabric_identity_object_id
  } : k => v if v != null }

  scope                = azurerm_monitor_data_collection_rule.results.id
  role_definition_name = "Monitoring Metrics Publisher"
  principal_id         = each.value
  principal_type       = "ServicePrincipal"
}

# --- The health model ----------------------------------------------------------

resource "azapi_resource" "health_model" {
  type      = "Microsoft.CloudHealth/healthmodels@${var.api_version}"
  name      = "hm-${local.base}-contracts"
  parent_id = local.group_id
  location  = var.location

  identity {
    type = "SystemAssigned"
  }

  body = { properties = {} }
}

# Reads metrics of the shared resources and the Log Analytics workspace.
resource "azurerm_role_assignment" "model" {
  for_each = toset(["Reader", "Monitoring Reader"])

  scope                = local.group_id
  role_definition_name = each.value
  principal_id         = azapi_resource.health_model.identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azapi_resource" "auth" {
  type      = "Microsoft.CloudHealth/healthmodels/authenticationsettings@${var.api_version}"
  name      = "monitoring-identity"
  parent_id = azapi_resource.health_model.id

  body = {
    properties = {
      displayName         = "Monitoring identity"
      authenticationKind  = "ManagedIdentity"
      managedIdentityName = "SystemAssigned"
    }
  }
}

resource "azapi_resource" "platform" {
  type      = "Microsoft.CloudHealth/healthmodels/entities@${var.api_version}"
  name      = "data-platform"
  parent_id = azapi_resource.health_model.id

  body = {
    properties = {
      displayName    = "Data platform"
      canvasPosition = { x = 0, y = 150 }
    }
  }
}

resource "azapi_resource" "shared" {
  for_each = local.shared

  type      = "Microsoft.CloudHealth/healthmodels/entities@${var.api_version}"
  name      = each.key
  parent_id = azapi_resource.health_model.id

  body = {
    properties = {
      displayName    = each.value.displayName
      impact         = each.value.impact
      canvasPosition = each.value.position
      signalGroups = {
        azureResource = {
          authenticationSetting = azapi_resource.auth.name
          azureResourceId       = "${local.group_id}/providers/${each.value.resourceType}/${each.value.resourceName}"
          azureResourceKind     = each.value.kind
          resourceHealth        = { enabled = "Enabled" }
          signals = [{
            name            = lower(each.value.metric.name)
            displayName     = each.value.metric.name
            signalKind      = "AzureResourceMetric"
            refreshInterval = "PT15M"
            dataUnit        = each.value.metric.unit
            metricNamespace = each.value.resourceType
            metricName      = each.value.metric.name
            timeGrain       = "PT15M"
            aggregationType = each.value.metric.aggregation
            evaluationRules = {
              degradedRule  = { operator = each.value.metric.operator, threshold = each.value.metric.degraded }
              unhealthyRule = { operator = each.value.metric.operator, threshold = each.value.metric.unhealthy }
            }
          }]
        }
      }
    }
  }
}

resource "azapi_resource" "root_relationship" {
  type      = "Microsoft.CloudHealth/healthmodels/relationships@${var.api_version}"
  name      = "root-to-platform"
  parent_id = azapi_resource.health_model.id

  body = {
    properties = {
      parentEntityName = azapi_resource.health_model.name
      childEntityName  = azapi_resource.platform.name
    }
  }
}
