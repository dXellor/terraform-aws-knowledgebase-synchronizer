data "aws_caller_identity" "current" {}

locals {
  name                = "kb-sync-example"
  datasources         = toset(["docs", "faq"])
  embedding_model_arn = "arn:aws:bedrock:${var.region}::foundation-model/amazon.titan-embed-text-v2:0"
  embedding_dimension = 1024
}

### Source buckets

resource "aws_s3_bucket" "source" {
  for_each = local.datasources

  bucket_prefix = "${local.name}-${each.key}-"
  force_destroy = true
}

# Required by the module: without this, S3 changes never reach EventBridge
resource "aws_s3_bucket_notification" "source" {
  for_each = local.datasources

  bucket      = aws_s3_bucket.source[each.key].id
  eventbridge = true
}

### Vector store

resource "aws_s3vectors_vector_bucket" "this" {
  vector_bucket_name = "${local.name}-${data.aws_caller_identity.current.account_id}"
  force_destroy      = true
}

resource "aws_s3vectors_index" "this" {
  index_name         = local.name
  vector_bucket_name = aws_s3vectors_vector_bucket.this.vector_bucket_name
  data_type          = "float32"
  dimension          = local.embedding_dimension
  distance_metric    = "cosine"

  # Bedrock stores the chunk text here, which can exceed the filterable metadata size limit
  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"]
  }
}

### Knowledge base

resource "aws_iam_role" "knowledge_base" {
  name_prefix = "${local.name}-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "bedrock.amazonaws.com" }
      Condition = {
        StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
        ArnLike      = { "aws:SourceArn" = "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:knowledge-base/*" }
      }
    }]
  })
}

resource "aws_iam_role_policy" "knowledge_base" {
  role = aws_iam_role.knowledge_base.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "bedrock:InvokeModel"
        Resource = local.embedding_model_arn
      },
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = [for bucket in aws_s3_bucket.source : bucket.arn]
      },
      {
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = [for bucket in aws_s3_bucket.source : "${bucket.arn}/*"]
      },
      {
        Effect = "Allow"
        Action = [
          "s3vectors:PutVectors",
          "s3vectors:GetVectors",
          "s3vectors:DeleteVectors",
          "s3vectors:QueryVectors",
          "s3vectors:GetIndex",
        ]
        Resource = aws_s3vectors_index.this.index_arn
      },
    ]
  })
}

resource "aws_bedrockagent_knowledge_base" "this" {
  name     = local.name
  role_arn = aws_iam_role.knowledge_base.arn

  knowledge_base_configuration {
    type = "VECTOR"

    vector_knowledge_base_configuration {
      embedding_model_arn = local.embedding_model_arn

      embedding_model_configuration {
        bedrock_embedding_model_configuration {
          dimensions          = local.embedding_dimension
          embedding_data_type = "FLOAT32"
        }
      }
    }
  }

  storage_configuration {
    type = "S3_VECTORS"

    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.this.index_arn
    }
  }

  depends_on = [aws_iam_role_policy.knowledge_base]
}

resource "aws_bedrockagent_data_source" "this" {
  for_each = local.datasources

  name              = each.key
  knowledge_base_id = aws_bedrockagent_knowledge_base.this.id

  data_source_configuration {
    type = "S3"

    s3_configuration {
      bucket_arn = aws_s3_bucket.source[each.key].arn
    }
  }
}

### Automatic sync

module "kb_synchronizer" {
  source  = "dxellor/knowledgebase-synchronizer/aws"
  version = "~> 0.1"

  region                    = var.region
  prefix                    = local.name
  knowledgebase_datasources = aws_bedrockagent_data_source.this
}
