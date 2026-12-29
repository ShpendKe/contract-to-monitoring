variable "subscription_id" {
  description = "The subscription of the demo."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group with the shared resources: terraform -chdir=../prerequisites output -raw resource_group_name"
  type        = string

  validation {
    condition     = startswith(var.resource_group_name, "rg-")
    error_message = "Use the resource group from prerequisites/. Its name starts with rg-."
  }
}

variable "location" {
  description = "Region of the shared resources."
  type        = string
  default     = "switzerlandnorth"
}

variable "api_version" {
  description = "API version of Microsoft.CloudHealth. 2026-11-01 is the GA version."
  type        = string
  default     = "2026-11-01"
}

variable "databricks_identity_object_id" {
  description = "Object ID of the managed identity behind the Databricks service credential. Null skips the role."
  type        = string
  default     = null
}

variable "fabric_identity_object_id" {
  description = "Object ID of the service principal the Fabric notebook signs in with. Null skips the role."
  type        = string
  default     = null
}
