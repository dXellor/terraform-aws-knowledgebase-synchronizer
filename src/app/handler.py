import json
import logging
from typing import Any

from app.datasources import KB_DATASOURCE_DEFINITIONS, KbDatasource
from app.helpers import bedrock, dynamo, events, stepfunctions

logger = logging.getLogger()
logger.setLevel(logging.INFO)

def handle_s3_event(event: dict[str, Any]) -> None:
    logger.info("Handling S3 trigger")
    bucket = event["Records"][0]["s3"]["bucket"]["name"]
    key = event["Records"][0]["s3"]["object"]["key"]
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
        logger.info("Sync failed - restarting sync")
        start_sync(ds)
    elif status == "COMPLETE":
        if dynamo.get_sync_required(ds):
            logger.info("Sync complete and SYNC_REQ=true - starting new sync")
            start_sync(ds)
        else:
            logger.info("Sync complete and SYNC_REQ=false - nothing to do")
    else:
        logger.info("Unhandled ingestion status %s - ignoring", status)

def start_sync(ds: KbDatasource) -> None:
    """Start the sync job && its poller; If blocked mark datasource for required sync job."""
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
