# -*- coding: utf-8 -*-
"""Row accounting: every row read is either written or dropped for a stated reason."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

from sqlalchemy import text

from database.session import SessionLocal, require_identifier
from etl.loaders.db_loader import DBLoader

REASON_DUPLICATE = "duplicate_natural_key"
REASON_NOT_NULL = "not_null"
REASON_NULL_LOCATION = "null_location_id"

DIGEST_SIZE_LIMIT = 256 * 1024 * 1024


def file_digest(path: Any) -> Dict[str, Any]:
    """SHA-256 and size of an input file, or size only when it is very large."""
    candidate = Path(str(path))
    if not candidate.is_file():
        return {"path": str(candidate), "exists": False}
    size = candidate.stat().st_size
    entry: Dict[str, Any] = {"path": str(candidate), "bytes": int(size)}
    if size <= DIGEST_SIZE_LIMIT:
        digest = hashlib.sha256()
        with open(candidate, "rb") as handle:
            for block in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(block)
        entry["sha256"] = digest.hexdigest()
    return entry


@dataclass
class TableAudit:
    """Accounting for one target table loaded from one source."""

    table: str
    rows_staged: int = 0
    rows_written: int = 0
    rows_before: int = 0
    rows_after: int = 0
    reasons: Dict[str, int] = field(default_factory=dict)
    notes: Dict[str, int] = field(default_factory=dict)

    @property
    def rows_dropped(self) -> int:
        """Rows this table discarded before they reached the database."""
        return sum(self.reasons.values())

    @property
    def rows_inserted(self) -> int:
        """Rows added to the table, from the before and after counts."""
        return max(0, self.rows_after - self.rows_before)

    @property
    def rows_updated(self) -> int:
        """Rows that existed already and were overwritten."""
        return max(0, self.rows_written - self.rows_inserted)

    @property
    def rows_unexplained(self) -> int:
        """Rows staged minus written minus dropped. Must be zero."""
        return self.rows_staged - self.rows_written - self.rows_dropped

    def stage(self, count: int) -> None:
        """Rows handed to load_table, before any column or key hygiene."""
        if count > 0:
            self.rows_staged += int(count)

    def drop(self, reason: str, count: int = 1) -> None:
        """Staged rows discarded before they reached the database."""
        if count > 0:
            key = str(reason)
            self.reasons[key] = self.reasons.get(key, 0) + int(count)

    def note(self, key: str, count: int = 1) -> None:
        """A non-drop fact about the rows, such as a rate NULLed by a merge."""
        if count > 0:
            name = str(key)
            self.notes[name] = self.notes.get(name, 0) + int(count)

    def as_dict(self) -> Dict[str, Any]:
        """Plain dict, with the derived counts spelled out."""
        return {
            "table": self.table,
            "rows_staged": self.rows_staged,
            "rows_written": self.rows_written,
            "rows_inserted": self.rows_inserted,
            "rows_updated": self.rows_updated,
            "rows_dropped": self.rows_dropped,
            "rows_unexplained": self.rows_unexplained,
            "drop_reasons": dict(sorted(self.reasons.items())),
            "notes": dict(sorted(self.notes.items())),
        }


class AuditLedger:
    """One run's row accounting and timing, per source and per target table."""

    def __init__(self, run_id: str = "", config_path: Any = None,
                 registry_digest: str = "") -> None:
        self.run_id = str(run_id or "")
        self.config_path = None if config_path is None else str(config_path)
        self.registry_digest = str(registry_digest or "")
        self.started_at = datetime.utcnow().isoformat(timespec="seconds")
        self._tables: Dict[tuple, TableAudit] = {}
        self._files: List[Dict[str, Any]] = []
        self._sources: Dict[str, Dict[str, Any]] = {}

    def table(self, source_key: str, table_name: str) -> TableAudit:
        """The audit record for one source and one target table."""
        key = (str(source_key), str(table_name))
        audit = self._tables.get(key)
        if audit is None:
            audit = TableAudit(table=str(table_name))
            self._tables[key] = audit
        return audit

    def note_drop(self, source_key: str, table_name: str, reason: str,
                  count: int = 1) -> None:
        """Rows discarded after load_table had counted them as staged."""
        self.table(source_key, table_name).drop(reason, count)

    def discard_before_load(self, source_key: str, table_name: str, reason: str,
                            count: int = 1) -> None:
        """Rows removed before load_table saw them: staged here, then dropped."""
        audit = self.table(source_key, table_name)
        audit.stage(count)
        audit.drop(reason, count)

    def note(self, source_key: str, table_name: str, key: str,
             count: int = 1) -> None:
        """Record a non-drop fact about the rows of one table."""
        self.table(source_key, table_name).note(key, count)

    def source_start(self, source_key: str) -> None:
        """Mark a source as started, for the performance table."""
        entry = self._sources.setdefault(str(source_key), {})
        entry["started_at"] = datetime.utcnow().isoformat(timespec="seconds")

    def source_finish(self, source_key: str, *, ok: bool, files: int = 0) -> None:
        """Close a source's timing record and derive its duration."""
        entry = self._sources.setdefault(str(source_key), {})
        finished = datetime.utcnow()
        entry["finished_at"] = finished.isoformat(timespec="seconds")
        entry["ok"] = bool(ok)
        entry["files"] = int(files)
        started = entry.get("started_at")
        if started:
            elapsed = finished - datetime.fromisoformat(started)
            entry["seconds"] = round(elapsed.total_seconds(), 3)
        for (key, table), audit in self._tables.items():
            if key != str(source_key):
                continue
            entry["rows_written"] = entry.get("rows_written", 0) + audit.rows_written
            entry["rows_staged"] = entry.get("rows_staged", 0) + audit.rows_staged
            entry.setdefault("tables", []).append(table)
        if "tables" in entry:
            entry["tables"] = sorted(entry["tables"])

    def file_read(self, source_key: str, path: Any, rows: int,
                 **extra: Any) -> None:
        """Record one input file, its digest, and how many rows were parsed."""
        entry = file_digest(path)
        entry.update({"source_key": str(source_key), "rows_parsed": int(rows)})
        entry.update(extra)
        self._files.append(entry)

    def sources(self) -> List[Dict[str, Any]]:
        """One row per source, with its duration and throughput."""
        out: List[Dict[str, Any]] = []
        for key in sorted(self._sources):
            entry = dict(self._sources[key])
            entry["source_key"] = key
            seconds = float(entry.get("seconds") or 0.0)
            written = int(entry.get("rows_written") or 0)
            entry["rows_per_second"] = round(written / seconds, 1) if seconds else None
            entry["bytes"] = sum(
                int(item.get("bytes") or 0) for item in self._files
                if item.get("source_key") == key)
            entry["files"] = int(entry.get("files") or 0)
            out.append(entry)
        return out

    def reconciliation(self) -> List[Dict[str, Any]]:
        """One row per source and table, for the completeness table."""
        out: List[Dict[str, Any]] = []
        for (source_key, _table), audit in sorted(self._tables.items()):
            entry = audit.as_dict()
            entry["source_key"] = source_key
            out.append(entry)
        return out

    def imbalanced(self) -> List[Dict[str, Any]]:
        """Every table whose staged rows are not written plus dropped."""
        return [row for row in self.reconciliation()
                if row["rows_unexplained"] != 0]

    def as_dict(self) -> Dict[str, Any]:
        """The whole ledger, JSON-serialisable and deterministic."""
        return {
            "run_id": self.run_id,
            "config_path": self.config_path,
            "registry_digest": self.registry_digest,
            "started_at": self.started_at,
            "files": sorted(self._files, key=lambda e: e["path"]),
            "sources": self.sources(),
            "tables": self.reconciliation(),
            "imbalanced": self.imbalanced(),
        }

    def write(self, path: Any) -> Path:
        """Write the ledger as canonical JSON and return the path."""
        target = Path(str(path))
        target.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(self.as_dict(), indent=2, sort_keys=True) + "\n"
        target.write_text(payload, encoding="utf-8")
        return target


class AuditedLoader(DBLoader):
    """A ``DBLoader`` that records every table it touches into an ``AuditLedger``."""

    def __init__(self, ledger: AuditLedger, source_key: str, **kwargs: Any) -> None:
        """Bind the loader to a ledger and to the source being ingested."""
        if ledger is None:
            raise ValueError(
                "AuditedLoader needs an AuditLedger; pass ledger=None to "
                "run_ingestion_for_source instead of building this class.")
        super().__init__(**kwargs)
        self.ledger = ledger
        self.source_key = str(source_key)

    def load_table(self, table_name: str, df) -> int:
        """Load one table, recording staged, written and row-count deltas."""
        audit = self.ledger.table(self.source_key, table_name)
        audit.stage(len(df))
        before = self.count_rows(table_name)
        try:
            written = super().load_table(table_name, df)
        except Exception as exc:
            changed = max(0, self.count_rows(table_name) - before)
            audit.rows_before += before
            audit.rows_after += self.count_rows(table_name)
            audit.rows_written += changed
            if len(df) > changed:
                self.ledger.note_drop(self.source_key, table_name,
                                      f"load_failed:{type(exc).__name__}",
                                      len(df) - changed)
            raise
        audit.rows_before += before
        audit.rows_after += self.count_rows(table_name)
        audit.rows_written += int(written)
        return written

    def drop(self, table_name: str, reason: str, count: int = 1) -> None:
        """Rows the caller removed before load_table saw them."""
        self.ledger.discard_before_load(self.source_key, table_name, reason, count)

    def _note_drop(self, table_name: str, reason: str, count: int = 1) -> None:
        """Rows load_table discarded after staging them."""
        self.ledger.note_drop(self.source_key, table_name, reason, count)

    def _note(self, table_name: str, key: str, count: int = 1) -> None:
        """A non-drop fact about one table's rows."""
        self.ledger.note(self.source_key, table_name, key, count)

    @staticmethod
    def count_rows(table_name: str) -> int:
        """The current row count of one table, or 0 when it is unreadable."""
        try:
            name = require_identifier(table_name, what="table name")
        except ValueError:
            return 0
        try:
            with SessionLocal() as session:
                return int(session.execute(
                    text(f"SELECT COUNT(*) FROM {name}")).scalar() or 0)
        except Exception:
            return 0


__all__ = [
    "REASON_DUPLICATE", "REASON_NOT_NULL", "REASON_NULL_LOCATION",
    "AuditLedger", "AuditedLoader", "TableAudit", "file_digest",
]