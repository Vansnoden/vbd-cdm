#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Build the manuscript tables from one run's artefacts."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

import yaml
from sqlalchemy import inspect, text

from database.session import SessionLocal
from evaluation.checks import governed_summary

LEDGER_GLOB = "outputs/audit/ingest_*.json"
EVAL_REPORT = "outputs/evaluation/evaluation_report.json"
GOLD_SUMMARY = "outputs/evaluation/gold_summary.json"
CONFIG = "base_config.yaml"


def _cell(value: Any) -> str:
    """A table cell: '' for None, thousands for counts, compact for floats."""
    if value is None:
        return ""
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, float):
        return f"{value:.4g}"
    if isinstance(value, int):
        return f"{value:,}"
    return str(value).replace("|", "/")


def _table(headers: Sequence[str], rows: Iterable[Sequence[Any]]) -> str:
    """A GitHub-flavoured markdown table."""
    lines = ["| " + " | ".join(headers) + " |",
             "|" + "|".join("---" for _ in headers) + "|"]
    for row in rows:
        lines.append("| " + " | ".join(_cell(value) for value in row) + " |")
    return "\n".join(lines)


def _load_json(path: Path) -> Optional[Dict[str, Any]]:
    """Parsed JSON, or None with a note when absent or unreadable."""
    if not path.is_file():
        print(f"  absent: {path.relative_to(PROJECT_ROOT)}")
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        print(f"  unreadable: {path}: {exc}")
        return None


def _latest_ledger() -> Optional[Path]:
    """The newest ingest ledger under outputs/audit."""
    files = sorted(PROJECT_ROOT.glob(LEDGER_GLOB),
                   key=lambda path: path.stat().st_mtime)
    return files[-1] if files else None


def _source_names() -> Dict[str, str]:
    """``{source_key: source_name}`` from the run configuration."""
    path = PROJECT_ROOT / CONFIG
    try:
        document = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    except (OSError, yaml.YAMLError) as exc:
        print(f"  cannot read {path.name}: {exc}")
        return {}
    return {
        str(key): str((value or {}).get("source_name") or key)
        for key, value in (document.get("data_sources") or {}).items()
    }


def table_sources(ledger: Optional[Dict[str, Any]],
                  names: Dict[str, str]) -> Tuple[str, List[List[Any]]]:
    """T1: one row per source, with files, rows, bytes and duration."""
    if not ledger:
        return "no ingest ledger", []
    files_by_source: Dict[str, int] = {}
    digest_by_source: Dict[str, str] = {}
    for entry in ledger.get("files") or []:
        key = str(entry.get("source_key") or "")
        files_by_source[key] = files_by_source.get(key, 0) + 1
        if entry.get("sha256") and key not in digest_by_source:
            digest_by_source[key] = str(entry["sha256"])[:12]

    rows: List[List[Any]] = []
    for entry in ledger.get("sources") or []:
        key = str(entry.get("source_key") or "")
        if key not in names:
            continue
        rows.append([
            names.get(key, key),
            files_by_source.get(key, entry.get("files") or 0),
            entry.get("rows_staged"),
            entry.get("rows_written"),
            entry.get("bytes"),
            entry.get("seconds"),
            entry.get("ok"),
            digest_by_source.get(key, ""),
        ])
    return "one row per configured source", rows


def table_schema(session) -> Tuple[str, List[List[Any]]]:
    """T2: every CDM table, its rows, and whether the case study populated it."""
    try:
        present = set(inspect(session.get_bind()).get_table_names())
    except Exception:
        return "schema unreadable", []
    rows: List[List[Any]] = []
    for name in sorted(t for t in present if t.startswith(("dim_", "fact_"))):
        try:
            count = int(session.execute(
                text(f"SELECT COUNT(*) FROM {name}")).scalar() or 0)
        except Exception:
            continue
        rows.append([name, "dimension" if name.startswith("dim_") else "fact",
                     count, count > 0])
    return "every dim_ and fact_ table", rows


def table_checks(report: Optional[Dict[str, Any]]) -> Tuple[str, List[List[Any]]]:
    """T3: the verification checks, with status, metric and detail."""
    if not report:
        return "no evaluation report", []
    rows = [[entry["check_id"], entry["title"], entry["status"],
             entry.get("metric"), entry.get("detail")]
            for entry in report.get("checks") or []]
    return f"run {report.get('run_id') or '(none)'}", rows


def table_gold(summary: Optional[Dict[str, Any]]) -> Tuple[str, List[List[Any]]]:
    """T4: measured semantic fidelity per governed field."""
    if not summary:
        return "no gold standard", []
    rows = []
    for entry in list(summary.get("fields") or []) + [summary.get("overall") or {}]:
        if not entry:
            continue
        rows.append([entry.get("field"), entry.get("sampled"), entry.get("labelled"),
                     entry.get("coverage"), entry.get("precision"),
                     entry.get("recall"), entry.get("wrong_concept_rate"),
                     entry.get("withhold_precision"),
                     entry.get("kappa"), entry.get("kappa_pairs")])
    return (f"{summary.get('labelled_total', '')} labelled row(s), floor "
            f"{summary.get('precision_floor')}"), rows


def table_accounting(ledger: Optional[Dict[str, Any]],
                     names: Dict[str, str]) -> Tuple[str, List[List[Any]]]:
    """T5: staged, written, inserted, updated, dropped and unexplained."""
    if not ledger:
        return "no ingest ledger", []
    rows: List[List[Any]] = []
    for entry in ledger.get("tables") or []:
        key = str(entry.get("source_key") or "")
        reasons = "; ".join(f"{k}={v}" for k, v in
                            (entry.get("drop_reasons") or {}).items())
        notes = "; ".join(f"{k}={v}" for k, v in
                          (entry.get("notes") or {}).items())
        rows.append([names.get(key, key), entry.get("table"),
                     entry.get("rows_staged"), entry.get("rows_inserted"),
                     entry.get("rows_updated"), entry.get("rows_dropped"),
                     entry.get("rows_unexplained"),
                     "; ".join(filter(None, [reasons, notes]))])
    return f"{len(ledger.get('imbalanced') or [])} unbalanced table(s)", rows


def table_coverage(session) -> Tuple[str, List[List[Any]]]:
    """T6: distinct values and decisions per governed field."""
    try:
        frame = governed_summary(session)
    except Exception as exc:
        return f"coverage unreadable: {exc}", []
    if frame.empty:
        return "fact_concept_map is empty", []
    rows = [[row["field"], row["distinct_values"], row["recorded"],
             row["auto_accepted"], row["needs_review"], row["unresolved"],
             row["applied_share"]]
            for row in frame.to_dict(orient="records")]
    return f"{len(rows)} governed field(s)", rows


def table_performance(ledger: Optional[Dict[str, Any]],
                      names: Dict[str, str]) -> Tuple[str, List[List[Any]]]:
    """T7: wall time and throughput per source."""
    if not ledger:
        return "no ingest ledger", []
    rows = []
    total_seconds = total_rows = 0.0
    for entry in ledger.get("sources") or []:
        key = str(entry.get("source_key") or "")
        seconds = entry.get("seconds")
        written = entry.get("rows_written") or 0
        if isinstance(seconds, (int, float)):
            total_seconds += float(seconds)
        total_rows += float(written or 0)
        rows.append([names.get(key, key), seconds, written,
                     entry.get("rows_per_second"), entry.get("files"),
                     entry.get("ok")])
    rows.append(["(all sources)", round(total_seconds, 1), int(total_rows),
                 round(total_rows / total_seconds, 1) if total_seconds else None,
                 sum(int(e.get("files") or 0) for e in ledger.get("sources") or []),
                 all(e.get("ok") for e in ledger.get("sources") or [])])
    return f"{round(total_seconds / 60.0, 1)} minute(s) wall time", rows


def build(session) -> Dict[str, Dict[str, Any]]:
    """Every table, keyed by its identifier, with its caption and rows."""
    names = _source_names()
    ledger_path = _latest_ledger()
    ledger = _load_json(ledger_path) if ledger_path else None
    if ledger_path:
        print(f"  ledger: {ledger_path.relative_to(PROJECT_ROOT)}")
    report = _load_json(PROJECT_ROOT / EVAL_REPORT)
    gold = _load_json(PROJECT_ROOT / GOLD_SUMMARY)

    definitions: List[Tuple[str, str, Sequence[str], Tuple[str, List[List[Any]]]]] = [
        ("T1", "Data sources ingested", (
            "source", "files", "rows staged", "rows written", "bytes",
            "seconds", "ok", "sha256"), table_sources(ledger, names)),
        ("T2", "CDM schema and case-study coverage", (
            "table", "kind", "rows", "populated"), table_schema(session)),
        ("T3", "Integration verification", (
            "id", "check", "status", "metric", "detail"), table_checks(report)),
        ("T4", "Semantic fidelity against a gold standard", (
            "field", "sampled", "labelled", "coverage", "precision", "recall",
            "wrong concept", "withhold precision", "kappa", "kappa n"),
         table_gold(gold)),
        ("T5", "Row accounting by source and table", (
            "source", "table", "staged", "inserted", "updated", "dropped",
            "unexplained", "reasons and notes"), table_accounting(ledger, names)),
        ("T6", "Vocabulary coverage by field", (
            "field", "distinct", "recorded", "auto accepted", "needs review",
            "unresolved", "applied share"), table_coverage(session)),
        ("T7", "Ingestion performance", (
            "source", "seconds", "rows written", "rows/s", "files", "ok"),
         table_performance(ledger, names)),
    ]

    out: Dict[str, Dict[str, Any]] = {}
    for identifier, title, headers, (note, rows) in definitions:
        out[identifier] = {
            "title": title,
            "note": note,
            "headers": list(headers),
            "rows": rows,
            "markdown": _table(headers, rows) if rows
                        else f"_No rows: {note}._",
        }
    return out


def main(argv: Optional[List[str]] = None) -> int:
    """Build every table, write one file each, and a combined document."""
    parser = argparse.ArgumentParser(
        prog="build_tables.py",
        description="Build the manuscript tables from one run's artefacts.")
    parser.add_argument("--out", type=Path, default=PROJECT_ROOT / "paper" / "tables")
    args = parser.parse_args(argv)

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    session = SessionLocal()
    try:
        tables = build(session)
    finally:
        session.close()

    combined = ["# Manuscript tables", ""]
    for identifier in sorted(tables):
        entry = tables[identifier]
        path = out_dir / f"{identifier}.md"
        path.write_text(f"**{entry['title']}**\n\n{entry['markdown']}\n",
                        encoding="utf-8")
        combined.extend([
            f"## {identifier}. {entry['title']}", "",
            f"_{entry['note']}_", "", entry["markdown"], "",
        ])
        print(f"  {identifier:<4} {entry['title']:<46} {len(entry['rows'])} row(s)")

    (out_dir / "tables.md").write_text("\n".join(combined) + "\n", encoding="utf-8")
    (out_dir / "tables.json").write_text(
        json.dumps(tables, indent=2, sort_keys=True, default=str) + "\n",
        encoding="utf-8")
    print(f"\nwrote {out_dir.relative_to(PROJECT_ROOT)}/tables.md")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())