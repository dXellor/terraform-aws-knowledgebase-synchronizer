data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {
  region = var.region
}

locals {
  kb_synchronizer_fn_name = var.prefix != "" ? "${var.prefix}-knowledge-base-synchronizer" : "knowledge-base-synchronizer"

  # Manually creating ARN to pass to StepFunctions to avoid circular dependencies
  kb_synchronizer_fn_arn = "arn:${data.aws_partition.current.partition}:lambda:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:function:${local.kb_synchronizer_fn_name}"

  kb_ingestion_job_status_call = "arn:${data.aws_partition.current.partition}:states:::aws-sdk:bedrockagent:getIngestionJob"

  kb_arns = distinct([
    for ds in var.knowledgebase_datasources :
    "arn:${data.aws_partition.current.partition}:bedrock:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:knowledge-base/${ds.knowledge_base_id}"
  ])

  datasources = {
    for key, ds in var.knowledgebase_datasources : key => {
      knowledge_base_id = ds.knowledge_base_id
      data_source_id    = ds.data_source_id
      bucket_name = try(
        split(":::", ds.data_source_configuration[0].s3_configuration[0].bucket_arn)[1],
        jsondecode(ds.data_source_configuration[0].managed_knowledge_base_connector_configuration[0].connector_parameters).connectionConfiguration.bucketName,
      )
    }
  }
}

/* -------------------------------------------------------------------------- */
/*                         Synchronization status table                       */
/* -------------------------------------------------------------------------- */

resource "aws_dynamodb_table" "kb_sync_status" {
  name         = var.prefix != "" ? "${var.prefix}-knowledgebase-sync-status" : "knowledgebase-sync-status"
  billing_mode = "PAY_PER_REQUEST"
  region       = data.aws_region.current.region

  hash_key  = "knowledgebase_id"
  range_key = "datasource_id"
  attribute {
    name = "knowledgebase_id"
    type = "S"
  }
  attribute {
    name = "datasource_id"
    type = "S"
  }

  tags = var.tags
}

/* -------------------------------------------------------------------------- */
/*                            Lambda synchronizer                             */
/* -------------------------------------------------------------------------- */

resource "aws_iam_role" "kb_synchronizer_fn" {
  name_prefix = "kb-synchronizer-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "kb_synchronizer_fn" {
  name_prefix = "kb-synchronizer-"
  role        = aws_iam_role.kb_synchronizer_fn.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:Query", "dynamodb:UpdateItem"]
        Resource = aws_dynamodb_table.kb_sync_status.arn
      },
      {
        Effect   = "Allow"
        Action   = "bedrock:StartIngestionJob"
        Resource = local.kb_arns
      },
      {
        Effect   = "Allow"
        Action   = "states:StartExecution"
        Resource = aws_sfn_state_machine.kb_synchronization_poller.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:${data.aws_partition.current.partition}:logs:*:${data.aws_caller_identity.current.account_id}:*"
      },
    ]
  })
}

data "archive_file" "kb_synchronizer_src" {
  type        = "zip"
  source_dir  = "${path.module}/src"
  output_path = "${path.module}/dist/main.zip"
  excludes    = [".venv", ".ruff_cache", "**/__pycache__/**"]
}

resource "aws_cloudwatch_log_group" "kb_synchronizer_fn" {
  name              = "/aws/lambda/${local.kb_synchronizer_fn_name}"
  region            = data.aws_region.current.region
  retention_in_days = 7

  tags = var.tags
}

resource "aws_lambda_function" "kb_synchronizer" {
  function_name    = local.kb_synchronizer_fn_name
  filename         = data.archive_file.kb_synchronizer_src.output_path
  source_code_hash = data.archive_file.kb_synchronizer_src.output_base64sha256
  handler          = "app.handler.handler"
  runtime          = "python3.12"

  memory_size = 512
  timeout     = 60

  role   = aws_iam_role.kb_synchronizer_fn.arn
  region = data.aws_region.current.region

  environment {
    variables = {
      KB_DATASOURCE_DEFINITIONS = jsonencode([
        for ds in local.datasources : {
          knowledgeBaseId = ds.knowledge_base_id
          dataSourceId    = ds.data_source_id
          s3Uri           = "s3://${ds.bucket_name}"
      }])
      DYNAMODB_TABLE           = aws_dynamodb_table.kb_sync_status.name
      POLLER_STATE_MACHINE_ARN = aws_sfn_state_machine.kb_synchronization_poller.arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.kb_synchronizer_fn]
  tags       = var.tags
}

/* -------------------------------------------------------------------------- */
/*                       Synchronization Status Poller                        */
/* -------------------------------------------------------------------------- */

resource "aws_iam_role" "kb_synchronization_poller" {
  name_prefix = "kb-ingestion-poller-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "states.amazonaws.com" }
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "kb_synchronization_poller" {
  name_prefix = "kb-ingestion-poller-"
  role        = aws_iam_role.kb_synchronization_poller.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "bedrock:GetIngestionJob"
        Resource = local.kb_arns
      },
      {
        Effect   = "Allow"
        Action   = "lambda:InvokeFunction"
        Resource = local.kb_synchronizer_fn_arn
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery",
          "logs:DeleteLogDelivery", "logs:ListLogDeliveries", "logs:PutResourcePolicy",
          "logs:DescribeResourcePolicies", "logs:DescribeLogGroups",
          "xray:PutTraceSegments", "xray:PutTelemetryRecords",
          "xray:GetSamplingRules", "xray:GetSamplingTargets",
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "kb_synchronization_poller" {
  name              = "/aws/vendedlogs/states/${var.prefix != "" ? "${var.prefix}-" : ""}knowledge-base-synchronization-poller"
  region            = data.aws_region.current.region
  retention_in_days = 30

  depends_on = [aws_iam_role_policy.kb_synchronization_poller]

  tags = var.tags
}

resource "aws_sfn_state_machine" "kb_synchronization_poller" {
  name     = var.prefix != "" ? "${var.prefix}-knowledge-base-synchronization-poller" : "knowledge-base-synchronization-poller"
  region   = data.aws_region.current.region
  role_arn = aws_iam_role.kb_synchronization_poller.arn
  type     = "STANDARD"

  definition = jsonencode({
    StartAt        = "WaitBeforePoll"
    TimeoutSeconds = 3600

    States = {
      WaitBeforePoll = {
        Type    = "Wait"
        Seconds = 10
        Next    = "GetIngestionJobStatus"
      }

      GetIngestionJobStatus = {
        Type     = "Task"
        Resource = local.kb_ingestion_job_status_call
        Parameters = {
          "KnowledgeBaseId.$" = "$.knowledgeBaseId"
          "DataSourceId.$"    = "$.dataSourceId"
          "IngestionJobId.$"  = "$.ingestionJobId"
        }
        ResultPath = "$.job"
        Next       = "IsJobDone"
      }

      IsJobDone = {
        Type = "Choice"
        Choices = [{
          Or = [
            for status in ["STARTING", "IN_PROGRESS"] : {
              Variable     = "$.job.IngestionJob.Status"
              StringEquals = status
            }
          ]
          Next = "WaitBeforePoll"
        }]
        Default = "NotifySyncFn"
      }

      NotifySyncFn = {
        Type     = "Task"
        Resource = local.kb_synchronizer_fn_arn
        Parameters = {
          source              = "ingestion-poll-complete"
          "knowledgeBaseId.$" = "$.knowledgeBaseId"
          "dataSourceId.$"    = "$.dataSourceId"
          "status.$"          = "$.job.IngestionJob.Status"
        }
        Retry = [{
          ErrorEquals = [
            "Lambda.ClientExecutionTimeoutException",
            "Lambda.ServiceException",
            "Lambda.AWSLambdaException",
            "Lambda.SdkClientException",
          ]
          IntervalSeconds = 2
          MaxAttempts     = 5
          BackoffRate     = 2
        }]
        End = true
      }
    }
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.kb_synchronization_poller.arn}:*"
    include_execution_data = true
    level                  = "ALL"
  }

  tags = var.tags
}

/* -------------------------------------------------------------------------- */
/*                   ### Event Bridge / S3 notifications                      */
/* -------------------------------------------------------------------------- */
/*         DATASOURCE BUCKET MUST HAVE eventbridge=true configured            */

data "aws_s3_bucket_notification" "source" {
  for_each = var.verify_eventbridge ? local.datasources : {}

  region = data.aws_region.current.region
  bucket = each.value.bucket_name

  lifecycle {
    postcondition {
      condition     = self.eventbridge
      error_message = "EventBridge is not enabled on bucket \"${each.value.bucket_name}\" (data source \"${each.key}\"). Set eventbridge = true in its aws_s3_bucket_notification."
    }
  }
}

resource "aws_cloudwatch_event_rule" "kb_datasource_changes" {
  name   = var.prefix != "" ? "${var.prefix}-knowledge-base-s3-changes" : "knowledge-base-s3-changes"
  region = data.aws_region.current.region

  event_pattern = jsonencode({
    source      = ["aws.s3"]
    detail-type = ["Object Created", "Object Deleted"]
    detail = {
      bucket = {
        name = distinct([for ds in local.datasources : ds.bucket_name])
      }
    }
  })

  tags = var.tags
}

resource "aws_cloudwatch_event_target" "kb_synchronizer" {
  rule   = aws_cloudwatch_event_rule.kb_datasource_changes.name
  region = data.aws_region.current.region
  arn    = aws_lambda_function.kb_synchronizer.arn
}

resource "aws_lambda_permission" "allow_event_bridge_trigger" {
  statement_id  = "allow_event_bridge_trigger"
  region        = data.aws_region.current.region
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.kb_synchronizer.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.kb_datasource_changes.arn
}
