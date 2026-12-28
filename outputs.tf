output "lambda_function_name" {
  description = "Name of the synchronizer Lambda function"
  value       = aws_lambda_function.kb_synchronizer.function_name
}

output "lambda_function_arn" {
  description = "ARN of the synchronizer Lambda function"
  value       = aws_lambda_function.kb_synchronizer.arn
}

output "state_machine_arn" {
  description = "ARN of the Step Functions state machine that polls ingestion jobs"
  value       = aws_sfn_state_machine.kb_synchronization_poller.arn
}

output "sync_status_table_name" {
  description = "Name of the DynamoDB table that stores the sync status of each data source"
  value       = aws_dynamodb_table.kb_sync_status.name
}
