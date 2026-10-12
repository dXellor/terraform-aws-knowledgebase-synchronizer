from typing import Any

POLL_COMPLETE_SOURCE = "ingestion-poll-complete"

def is_s3_event(event: dict[str, Any]) -> bool:
    records = event.get("Records")
    return bool(records) and records[0].get("eventSource") == "aws:s3"

def is_poll_complete_event(event: dict[str, Any]) -> bool:
    return event.get("source") == POLL_COMPLETE_SOURCE
