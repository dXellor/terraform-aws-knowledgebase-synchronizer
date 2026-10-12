import json
import logging
import os

import boto3

from app.datasources import KbDatasource

logger = logging.getLogger(__name__)
client = boto3.client("stepfunctions")
STATE_MACHINE_ARN = os.environ["POLLER_STATE_MACHINE_ARN"]


def start_poller(ds: KbDatasource, job_id: str) -> None:
    # Execution names stay reserved for 90 days, so job id is included to keep the name unique.
    name = f"{ds.knowledge_base_id}-{ds.data_source_id}-{job_id}"[:80]
    try:
        client.start_execution(
            stateMachineArn=STATE_MACHINE_ARN,
            name=name,
            input=json.dumps(
                {
                    "knowledgeBaseId": ds.knowledge_base_id,
                    "dataSourceId": ds.data_source_id,
                    "ingestionJobId": job_id,
                }
            ),
        )
    except client.exceptions.ExecutionAlreadyExists:
        logger.warning("Poller already started for ingestion job %s", job_id)
