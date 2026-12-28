import json
import logging
from typing import Any

from app.datasources import KB_DATASOURCE_DEFINITIONS, KbDatasource
from app.helpers import bedrock, dynamo, events, stepfunctions

logger = logging.getLogger()
logger.setLevel(logging.INFO)
MAX_RETRIES = 3

def handle_s3_event(event: dict[str, Any]) -> None:
    logger.info("Handling S3 trigger")
    bucket = event["detail"]["bucket"]["name"]
    key = event["detail"]["object"]["key"]
    matching_datasources = [definition for definition in KB_DATASOURCE_DEFINITIONS if definition.matches(bucket, key)]
    if not matching_datasources:
        logger.warning("Object s3://%s/%s does not match with any KB data source definition - ignoring", bucket, key)
        return
    for ds in matching_datasources:
        start_sync(ds)

def handle_poll_complete_event(event: dict[str, Any]) -> None:
    logger.info("Handling ingestion poll complete trigger")
    data_source_id = event["dataSourceId"]
    ds = next((definition for definition in KB_DATASOURCE_DEFINITIONS if definition.data_source_id == data_source_id), None)
    if ds is None:
        logger.warning("No KB data source definition found for data source %s - ignoring", data_source_id)
        return

    status = event["status"]
    logger.info("Ingestion job finished with status %s", status)

    if status == "FAILED":
        handle_failed_sync(ds)
    elif status == "COMPLETE":
        dynamo.reset_retry_count(ds)
    else:
        logger.info("Unhandled ingestion status %s - ignoring", status)

    start_next_pending_sync(ds)

def handle_failed_sync(ds: KbDatasource) -> None:
    retry = dynamo.increment_retry_count(ds)
    if retry > MAX_RETRIES:
        logger.error("Sync failed for %s after %s retries - giving up", ds.kb_datasource_id, MAX_RETRIES)
        dynamo.reset_retry_count(ds)
        return
    logger.warning("Sync failed for %s - queueing retry %s/%s", ds.kb_datasource_id, retry, MAX_RETRIES)
    dynamo.set_sync_required(ds, True)

def start_next_pending_sync(finished: KbDatasource) -> None:
    sync_required_ds = dynamo.get_sync_required_datasources(finished.knowledge_base_id)
    ready_to_process_ds = [
        definition for definition in KB_DATASOURCE_DEFINITIONS
        if definition.knowledge_base_id == finished.knowledge_base_id and definition.data_source_id in sync_required_ds
    ]

    if not ready_to_process_ds:
        logger.info("No pending syncs for knowledge base %s", finished.knowledge_base_id)
        return
    ready_to_process_ds.sort(key=lambda definition: definition == finished)
    start_sync(ready_to_process_ds[0])

def start_sync(ds: KbDatasource) -> None:
    job_id = bedrock.start_ingestion(ds)
    if job_id is not None:
        stepfunctions.start_poller(ds, job_id)
    dynamo.set_sync_required(ds, job_id is None)

def handler(event: dict[str, Any], context: Any) -> dict[str, int]:
    logger.info("Received event: %s", json.dumps(event))

    if events.is_s3_event(event):
        handle_s3_event(event)
    elif events.is_poll_complete_event(event):
        handle_poll_complete_event(event)
    else:
        logger.warning("Unknown event source - ignoring")

    return {"statusCode": 200}
