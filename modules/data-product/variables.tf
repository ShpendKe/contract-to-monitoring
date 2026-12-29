variable "contract_file" {
  description = "Path of the ODCS data contract of this product."
  type        = string
}

variable "health_model_id" {
  description = "Output health_model_id of the platform stack."
  type        = string
}

variable "log_analytics_workspace_id" {
  description = "Output log_analytics_workspace_id of the platform stack."
  type        = string
}

variable "api_version" {
  description = "API version of Microsoft.CloudHealth. 2026-11-01 is the GA version."
  type        = string
  default     = "2026-11-01"
}

variable "enable_alerts" {
  description = "Create an action group for the owner and alert when the product turns unhealthy. Replace the example.com owner first."
  type        = bool
  default     = false
}

variable "canvas_position" {
  description = "Where the product sits in the graph, in pixels. Without it, the portal stacks all entities in one column."
  type        = object({ x = number, y = number })
  default     = null
}
