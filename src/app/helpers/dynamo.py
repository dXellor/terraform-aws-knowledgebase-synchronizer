import logging
import os

import boto3
from boto3.dynamodb.conditions import Key

from app.datasources import KbDatasource

logger = logging.getLogger(__name__)
table = boto3.resource("dynamodb").Table(os.environ["DYNAMODB_TABLE"])

def _key(ds: KbDatasource) -> dict[str, str]:
    return {"knowledgebase_id": ds.knowledge_base_id, "datasource_id": ds.data_source_id}

def get_sync_required_datasources(knowledge_base_id: str) -> set[str]:
    response = table.query(
        KeyConditionExpression=Key("knowledgebase_id").eq(knowledge_base_id),
        ConsistentRead=True,
    )
    return {item["datasource_id"] for item in response["Items"] if item.get("sync_req")}

def set_sync_required(ds: KbDatasource, required: bool) -> None:
    table.update_item(
        Key=_key(ds),
        UpdateExpression="SET sync_req = :val",
        ExpressionAttributeValues={":val": required},
    )
    logger.info("Set sync_req=%s for %s", required, ds.kb_datasource_id)

def increment_retry_count(ds: KbDatasource) -> int:
    response = table.update_item(
        Key=_key(ds),
        UpdateExpression="ADD retry_count :one",
        ExpressionAttributeValues={":one": 1},
        ReturnValues="UPDATED_NEW",
    )
    return int(response["Attributes"]["retry_count"])

def reset_retry_count(ds: KbDatasource) -> None:
    table.update_item(
        Key=_key(ds),
        UpdateExpression="SET retry_count = :zero",
        ExpressionAttributeValues={":zero": 0},
    )
