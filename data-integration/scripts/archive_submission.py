#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Collect the submission artefacts into one directory and one zip."""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import zipfile
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

from sqlalchemy import text

from database.session import SessionLocal

ARTEFACTS: Dict[str, str] = {
    "evaluation_report.md": "outputs/evaluation/evaluation_report.md",
    "evaluation_report.json": "outputs/evaluation/evaluation_report.json",
    "gold_summary.md": "outputs/evaluation/gold_summary.md",
    "gold_summary.json": "outputs/evaluation/gold_summary.json",
    "schema_summary.csv": "outputs/schema_summary.csv",
    "inputs.csv": "data/inputs.csv",
    "requirements.lock": "requirements.lock",
    "config.yaml": "base_config.yaml",
}

EXPECTED_RUNS = 1


def manifest_row(session) -> Optional[Dict[str, Any]]:
    """The newest run_manifest row, as a dict."""
    try:
        row = session.execute(text(
            "SELECT run_id, started_at, finished_at, tool_version, git_sha, "
            "       registry_digest, config_sha256, package_versions, row_counts "
            "FROM run_manifest ORDER BY started_at DESC LIMIT :n"),
            {"n": EXPECTED_RUNS}).mappings().first()
    except Exception as exc:
        print(f"could not read run_manifest: {exc}", file=sys.stderr)
        return None
    return None if row is None else dict(row)


def manifest_counts(session) -> Dict[str, int]:
    """Rows per CDM table, so a reader can confirm the database matches."""
    counts: Dict[str, int] = {}
    try:
        names = [name for name in session.execute(text(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND (name LIKE 'dim_%' OR name LIKE 'fact_%') ORDER BY name"
        )).scalars()]
    except Exception:
        return counts
    for name in names:
        try:
            counts[name] = int(session.execute(
                text(f"SELECT COUNT(*) FROM {name}")).scalar() or 0)
        except Exception:
            continue
    return counts


def collect(out_dir: Path) -> List[Path]:
    """Copy every artefact that exists into ``out_dir``."""
    written: List[Path] = []
    for name, source in sorted(ARTEFACTS.items()):
        candidate = PROJECT_ROOT / source
        if not candidate.is_file():
            print(f"  missing: {source}")
            continue
        destination = out_dir / name
        shutil.copy2(candidate, destination)
        written.append(destination)
        print(f"  {source} -> {name}")
    return written


def main(argv: Optional[List[str]] = None) -> int:
    """Collect the artefacts, write the run summary, and zip the result."""
    parser = argparse.ArgumentParser(
        prog="archive_submission.py",
        description="Collect the submission artefacts into one directory and zip.")
    parser.add_argument("--out", type=Path, default=PROJECT_ROOT / "paper")
    parser.add_argument("--config", default="base_config.yaml")
    parser.add_argument("--zip", action="store_true",
                        help="also write a single zip beside the directory")
    args = parser.parse_args(argv)

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    session = SessionLocal()
    try:
        run = manifest_row(session)
        counts = manifest_counts(session)
    finally:
        session.close()

    payload = {
        "archived_at": datetime.utcnow().isoformat(timespec="seconds"),
        "config": args.config,
        "run": run,
        "row_counts": counts,
    }
    (out_dir / "run_summary.json").write_text(
        json.dumps(payload, indent=2, sort_keys=True, default=str) + "\n",
        encoding="utf-8")

    print(f"archiving into {out_dir}")
    written = collect(out_dir) + [out_dir / "run_summary.json"]
    if run is None:
        print("  warning: no run_manifest row, so the archive names no run")

    if args.zip:
        archive = out_dir.with_suffix(".zip")
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as bundle:
            for path in written:
                bundle.write(path, arcname=path.name)
        print(f"wrote {archive} ({archive.stat().st_size / 1024:.0f} KB)")

    print(f"{len(written)} artefact(s) archived")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())