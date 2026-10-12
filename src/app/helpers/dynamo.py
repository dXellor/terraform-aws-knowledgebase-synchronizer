import logging
import os

import boto3

from app.datasources import KbDatasource

logger = logging.getLogger(__name__)
table = boto3.resource("dynamodb").Table(os.environ["DYNAMODB_TABLE"])

def get_sync_required(kb: KbDatasource) -> bool:
    item = table.get_item(Key={"knowledge_base_ds_id": kb.kb_datasource_id}).get("Item")
    return bool(item and item.get("sync_req"))

def set_sync_required(kb: KbDatasource, required: bool) -> None:
    table.update_item(
        Key={"knowledge_base_ds_id": kb.kb_datasource_id},
        UpdateExpression="SET sync_req = :val",
        ExpressionAttributeValues={":val": required},
    )
    logger.info("Set sync_req=%s for %s", required, kb.kb_datasource_id)
