# AWS Bedrock Knowledge Base Automatic Synchronization

Terraform module that automatically runs synchronize/ingestion job on datasources within Amazon Bedrock knowledge bases when files change in their S3 buckets.

## How it works

![Solution diagram](docs/diagram.svg)

S3 object change → EventBridge → Lambda → Bedrock ingestion job → Step Functions waits for it to finish

- Changes made during a synchronization job trigger another job afterwards.
- Failed synchronizations are retried up to 3 times.

## Usage

```hcl
module "kb_synchronizer" {
  source  = "<namespace>/knowledgebase-synchronizer/aws"
  version = "~> 0.1"

  prefix = "my-app"
  knowledgebase_datasources = {
    docs = aws_bedrockagent_data_source.docs
  }
}
```

## Requirements

**EventBridge must be enabled on every source bucket.**
The module checks this configuration and fails if it is disabled.
Set `verify_eventbridge = false` to skip the check if you dont have permission to read this information.

```hcl
resource "aws_s3_bucket_notification" "docs" {
  bucket      = aws_s3_bucket.docs.id
  eventbridge = true
}
```

> [!IMPORTANT]
> A bucket can only have one `aws_s3_bucket_notification`. If yours already has one, add `eventbridge = true` to it.

## Limitations

- S3 data sources only (standard and managed connector).
- About 25 data sources per module call.
- Keep all data sources of one knowledge base in the same module call.

## Examples

- [Two S3 data sources](examples/two-s3-datasources)

## License

[MIT](LICENSE)