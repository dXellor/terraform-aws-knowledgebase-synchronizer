variable "region" {
  type        = string
  description = "AWS region. Must support Bedrock knowledge bases, S3 Vectors and Titan Text Embeddings V2"
  default     = null
}