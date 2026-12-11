#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Verify every input against data/inputs.csv, and record missing digests."""

from __future__ import annotations

import argparse
import csv
import hashlib
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

PROJECT_ROOT = Path(__file__).resolve().parent.parent
MANIFEST = PROJECT_ROOT / "data" / "inputs.csv"
COLUMNS = ("key", "source_name", "url", "version", "licence", "accessed",
           "path", "sha256")


def digest(path: Path) -> str:
    """SHA-256 of a file, streamed."""
    total = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            total.update(block)
    return total.hexdigest()


def check(manifest: Path = MANIFEST) -> List[Dict[str, Any]]:
    """One row per manifest entry, with its actual digest and verdict."""
    if not manifest.is_file():
        raise FileNotFoundError(f"input manifest not found: {manifest}")
    with open(manifest, encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))

    results: List[Dict[str, Any]] = []
    for row in rows:
        declared = (row.get("path") or "").strip()
        path = Path(declared)
        if not path.is_absolute():
            path = PROJECT_ROOT / path
        entry = dict(row)
        entry["resolved"] = str(path)
        entry["actual"] = ""
        if path.is_dir():
            entry["verdict"] = "directory"
        elif not path.is_file():
            entry["verdict"] = "missing"
        else:
            entry["actual"] = digest(path)
            expected = (row.get("sha256") or "").strip().lower()
            entry["verdict"] = ("unrecorded" if not expected
                                else "ok" if expected == entry["actual"]
                                else "changed")
        results.append(entry)
    return results


def write_manifest(results: List[Dict[str, Any]], manifest: Path = MANIFEST) -> Path:
    """Rewrite the manifest with each file's current digest."""
    with open(manifest, "w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(COLUMNS),
                                lineterminator="\n")
        writer.writeheader()
        for row in results:
            record = {key: row.get(key, "") for key in COLUMNS}
            record["sha256"] = row.get("actual") or row.get("sha256", "")
            writer.writerow(record)
    return manifest


def main(argv: Optional[List[str]] = None) -> int:
    """Print one line per input. Non-zero when one is missing or changed."""
    parser = argparse.ArgumentParser(
        prog="check_inputs.py",
        description="Verify the inputs listed in data/inputs.csv.")
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--write", action="store_true",
                        help="record the current digests into the manifest")
    args = parser.parse_args(argv)

    try:
        results = check(args.manifest)
    except FileNotFoundError as exc:
        print(exc, file=sys.stderr)
        return 2

    width = max((len(row["key"]) for row in results), default=3)
    bad = 0
    for row in results:
        verdict = row["verdict"]
        if verdict in ("missing", "changed"):
            bad += 1
        print(f"  {row['key']:<{width}}  {verdict:<12} {(row.get('actual') or '')[:16]}  {row['path']}")

    if args.write:
        write_manifest(results, args.manifest)
        print(f"\nrecorded digests in {args.manifest}")
        return 0

    counts: Dict[str, int] = {}
    for row in results:
        counts[row["verdict"]] = counts.get(row["verdict"], 0) + 1
    print("\n" + ", ".join(f"{key}={value}" for key, value in sorted(counts.items())))
    if bad:
        print(f"{bad} input(s) are missing or differ from the manifest",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())