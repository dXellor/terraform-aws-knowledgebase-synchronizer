import json
import os
from dataclasses import dataclass
from typing import Any
from urllib.parse import unquote_plus, urlparse

@dataclass(frozen=True)
class KbDatasource:
    data_source_id: str
    knowledge_base_id: str
    s3_uri: str

    @property
    def kb_datasource_id(self) -> str:
        return f"{self.knowledge_base_id}:{self.data_source_id}"

    @property
    def s3_bucket_name(self) -> str:
        return urlparse(self.s3_uri).netloc

    @property
    def s3_prefix(self) -> str:
        return urlparse(self.s3_uri).path.lstrip("/")

    def matches(self, bucket: str, key: str) -> bool:
        """Check a if object change matches to datasource setup"""
        return bucket == self.s3_bucket_name and unquote_plus(key).startswith(self.s3_prefix)


def _load_kb_datasource_definitions() -> list[KbDatasource]:
    raw = os.environ["KB_DATASOURCE_DEFINITIONS"]
    return [
        KbDatasource(
            data_source_id=definition["dataSourceId"],
            knowledge_base_id=definition["knowledgeBaseId"],
            s3_uri=definition["s3Uri"],
        )
        for definition in json.loads(raw)
    ]


KB_DATASOURCE_DEFINITIONS = _load_kb_datasource_definitions()
