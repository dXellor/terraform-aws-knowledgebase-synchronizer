variable "knowledgebase_datasources" {
  description = "Map of S3 data sources to sync (standard or managed connector). Accepts aws_bedrockagent_data_source resources directly."
  type = map(object({
    knowledge_base_id = string
    data_source_id    = string
    data_source_configuration = list(object({
      s3_configuration = optional(list(object({
        bucket_arn = string
      })), [])
      managed_knowledge_base_connector_configuration = optional(list(object({
        connector_parameters = optional(string)
      })), [])
    }))
  }))
  nullable = false

  validation {
    condition = alltrue([
      for ds in var.knowledgebase_datasources :
      try(length(ds.data_source_configuration[0].s3_configuration) == 1, false) ||
      try(jsondecode(ds.data_source_configuration[0].managed_knowledge_base_connector_configuration[0].connector_parameters).type == "S3", false)
    ])
    error_message = "Every data source must be an S3 data source."
  }
}

variable "verify_eventbridge" {
  type        = bool
  description = "Fail if a source bucket does not have EventBridge enabled."
  default     = true
}

variable "region" {
  type        = string
  description = "AWS region"
  default     = null
}

variable "prefix" {
  type        = string
  description = "String prefix that will be appended in front of resource names"
  default     = ""
}

variable "tags" {
  type        = map(string)
  description = "Tags to apply to knowledge base synchronizer provisioned resources"
  default     = {}
}
