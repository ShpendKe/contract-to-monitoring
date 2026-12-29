# ---------------------------------------------------------------------------
# One data contract in, the monitoring of one data product out (blog part 4).
#
# The platform team owns this module. Every product repo calls it with its own
# contract and keeps its own state. It creates the entity of the product, its
# signals and its place in the graph, and touches nothing else.
# ---------------------------------------------------------------------------

locals {
  contract  = yamldecode(file(var.contract_file))
  name      = local.contract.name
  owner     = one([for m in local.contract.team.members : m.username if try(m.role, "") == "owner"])
  custom    = { for p in try(local.contract.customProperties, []) : p.property => p.value }
  depends   = toset(try(local.custom["dependsOn"], []))
  ingestion = try(local.custom["ingestion"], null)
  serving   = try(local.custom["serving"], null)

  rules = flatten([for t in local.contract.schema : try(t.quality, [])])

  # Rules with the dimension timeliness tell if the data is late, all others if it is right
  late_rules    = [for r in local.rules : r if contains(["timeliness", "tm"], try(r.dimension, ""))]
  content_rules = [for r in local.rules : r if !contains(["timeliness", "tm"], try(r.dimension, ""))]

  # --- Two signals from the runner results: content and operation ---
  # The runner checks every rule every hour, so a result older than three hours is too old.
  result_signals = [
    for s in [
      {
        name        = "content"
        displayName = "Content (0 healthy, 1 degraded, 2 unhealthy)"
        ids         = [for r in local.content_rules : try(r.id, "")]
      },
      {
        name        = "operation"
        displayName = "Operation (0 healthy, 1 degraded, 2 unhealthy)"
        ids         = [for r in local.late_rules : try(r.id, "")]
      },
    ] : s if length(s.ids) > 0
  ]

  ingestion_sources = [for f in fileset(path.module, "ingestion/*.kql.tftpl") : trimsuffix(basename(f), ".kql.tftpl")]
  serving_sources   = [for f in fileset(path.module, "serving/*.kql.tftpl") : trimsuffix(basename(f), ".kql.tftpl")]

  resource_group_name = split("/", var.health_model_id)[4]
}

# Which shared resources exist? The health model itself knows.
data "azapi_resource" "dependency" {
  for_each = local.depends

  type             = "Microsoft.CloudHealth/healthmodels/entities@${var.api_version}"
  name             = each.key
  parent_id        = var.health_model_id
  ignore_not_found = true
}

resource "azapi_resource" "product" {
  type      = "Microsoft.CloudHealth/healthmodels/entities@${var.api_version}"
  name      = local.name
  parent_id = var.health_model_id

  body = {
    properties = merge(
      {
        displayName = "${title(replace(local.name, "-", " "))} (contract)"
        impact      = "Standard" # the default, set here so that Terraform notices a change from outside
        signalGroups = {
          azureLogAnalytics = {
            authenticationSetting           = "monitoring-identity" # created by the platform stack
            logAnalyticsWorkspaceResourceId = var.log_analytics_workspace_id
            signals = concat(
              [
                for s in local.result_signals : {
                  name            = s.name
                  displayName     = s.displayName
                  signalKind      = "LogAnalyticsQuery"
                  refreshInterval = "PT15M"
                  timeGrain       = "P1D"
                  dataUnit        = "Count"
                  valueColumnName = "score"
                  queryText = templatefile("${path.module}/signal.kql.tftpl", {
                    product = local.name
                    ids     = s.ids
                  })
                  evaluationRules = {
                    degradedRule  = { operator = "GreaterThanOrEqual", threshold = 1 }
                    unhealthyRule = { operator = "GreaterThanOrEqual", threshold = 2 }
                  }
                }
              ],
              # Optional third signal: did enough data arrive for this product?
              # The health model runs this query itself, no runner involved.
              [
                for i in local.ingestion[*] : {
                  name            = "ingestion"
                  displayName     = "Ingestion (rows or events in ${i.windowHours} h)"
                  signalKind      = "LogAnalyticsQuery"
                  refreshInterval = "PT15M"
                  timeGrain       = "PT${i.windowHours}H"
                  dataUnit        = "Count"
                  valueColumnName = "received"
                  queryText = templatefile("${path.module}/ingestion/${i.source}.kql.tftpl", {
                    product      = local.name
                    window_hours = i.windowHours
                  })
                  evaluationRules = {
                    degradedRule  = { operator = "LessThan", threshold = i.degradedBelow }
                    unhealthyRule = { operator = "LessThan", threshold = i.unhealthyBelow }
                  }
                }
              ],
              # The other end of the chain: do the requests for this product succeed?
              [
                for s in local.serving[*] : {
                  name            = "serving"
                  displayName     = "Serving (percent of requests that succeeded in ${s.windowHours} h)"
                  signalKind      = "LogAnalyticsQuery"
                  refreshInterval = "PT15M"
                  timeGrain       = "PT${s.windowHours}H"
                  dataUnit        = "Percent"
                  valueColumnName = "succeeded"
                  queryText = templatefile("${path.module}/serving/${s.source}.kql.tftpl", {
                    product      = local.name
                    window_hours = s.windowHours
                  })
                  evaluationRules = {
                    degradedRule  = { operator = "LessThan", threshold = s.degradedBelow }
                    unhealthyRule = { operator = "LessThan", threshold = s.unhealthyBelow }
                  }
                }
              ],
            )
          }
        }
      },
      var.enable_alerts ? {
        alerts = {
          unhealthy = {
            severity       = "Sev2"
            description    = "Data product ${local.name} breaks its contract"
            actionGroupIds = [azurerm_monitor_action_group.owner[0].id]
          }
        }
      } : {},
      var.canvas_position == null ? {} : { canvasPosition = var.canvas_position },
    )
  }

  # Stop the plan when the contract cannot be turned into monitoring.
  lifecycle {
    precondition {
      condition     = alltrue([for d in data.azapi_resource.dependency : d.exists])
      error_message = "dependsOn names that are not in the health model: ${join(", ", [for name, d in data.azapi_resource.dependency : name if !d.exists])}"
    }
    precondition {
      condition     = local.owner != null
      error_message = "The contract needs exactly one team member with the role owner."
    }
    precondition {
      condition     = alltrue([for r in local.rules : can(r.id) && contains(["warning", "error"], try(r.severity, ""))])
      error_message = "Every quality rule needs an id and a severity of warning or error."
    }
    precondition {
      condition     = alltrue([for r in local.rules : can(regex("^(\\S+ ){4}\\S+$", r.schedule)) if can(r.schedule)])
      error_message = "schedule needs five cron fields, such as 0 7 * * *."
    }
    precondition {
      condition     = alltrue([for r in local.rules : can(r.schedule) if strcontains(try(r.query, ""), "$${due_date}")])
      error_message = "A rule that uses due_date needs a schedule."
    }
    precondition {
      condition     = length(local.result_signals) > 0
      error_message = "A contract without rules has nothing to monitor."
    }
    precondition {
      condition     = local.ingestion == null || contains(local.ingestion_sources, try(local.ingestion.source, ""))
      error_message = "Unknown ingestion source. Known sources: ${join(", ", local.ingestion_sources)}"
    }
    precondition {
      condition     = local.ingestion == null || try(local.ingestion.windowHours >= 1 && local.ingestion.degradedBelow >= local.ingestion.unhealthyBelow, false)
      error_message = "ingestion needs windowHours, degradedBelow and unhealthyBelow. unhealthyBelow must not be the higher limit."
    }
    precondition {
      condition     = local.serving == null || contains(local.serving_sources, try(local.serving.source, ""))
      error_message = "Unknown serving source. Known sources: ${join(", ", local.serving_sources)}"
    }
    precondition {
      condition     = local.serving == null || try(local.serving.windowHours >= 1 && local.serving.degradedBelow >= local.serving.unhealthyBelow && local.serving.degradedBelow <= 100, false)
      error_message = "serving needs windowHours, degradedBelow and unhealthyBelow in percent. unhealthyBelow must not be the higher limit."
    }
  }
}

# Data platform -> product -> every shared resource it depends on
resource "azapi_resource" "relationship" {
  for_each = merge(
    { "platform-to-${local.name}" = { parent = "data-platform", child = local.name } },
    { for d in local.depends : "${local.name}-to-${d}" => { parent = local.name, child = d } },
  )

  type      = "Microsoft.CloudHealth/healthmodels/relationships@${var.api_version}"
  name      = each.key
  parent_id = var.health_model_id

  body = {
    properties = {
      parentEntityName = each.value.parent
      childEntityName  = each.value.child
    }
  }

  depends_on = [azapi_resource.product]
}

# --- Optional: tell the owner from the contract --------------------------------

resource "azurerm_monitor_action_group" "owner" {
  count = var.enable_alerts ? 1 : 0

  name                = "ag-${local.name}"
  resource_group_name = local.resource_group_name
  short_name          = substr(replace(local.name, "-", ""), 0, 12)

  email_receiver {
    name          = "owner"
    email_address = local.owner
  }
}
