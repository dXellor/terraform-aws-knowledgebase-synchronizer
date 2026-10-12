import logging

import boto3

from app.datasources import KbDatasource

logger = logging.getLogger(__name__)
client = boto3.client("bedrock-agent")

def start_ingestion(kb: KbDatasource) -> str | None:
    """Return the new job id, or None if blocked (already running / quota hit)."""
    try:
        response = client.start_ingestion_job(
            knowledgeBaseId=kb.knowledge_base_id,
            dataSourceId=kb.data_source_id,
        )
    except client.exceptions.ConflictException:
        logger.warning("Ingestion job already running for %s", kb.kb_datasource_id)
        return None
    except client.exceptions.ServiceQuotaExceededException:
        logger.warning("Account ingestion job limit reached for %s", kb.kb_datasource_id)
        return None

    job_id = response["ingestionJob"]["ingestionJobId"]
    logger.info("Started ingestion job %s for %s", job_id, kb.kb_datasource_id)
    return job_id
