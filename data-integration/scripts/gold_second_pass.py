#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""gold_second_pass.py - blind a labelling CSV, then merge a second opinion."""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path
from typing import Dict, List, Sequence, Tuple

SECOND = ("gold_decision_2", "gold_concept_2", "adjudicator_2")
FIRST = ("gold_decision", "gold_concept", "adjudicator")
KEY = ("field", "source_value")


def read(path: Path) -> Tuple[List[Dict[str, str]], List[str]]:
    """Every row of a labelling CSV, plus its column order."""
    with open(path, encoding="utf-8", newline="") as handle:
        reader = csv.DictReader(handle)
        return [dict(row) for row in reader], list(reader.fieldnames or [])


def write(path: Path, columns: Sequence[str],
          rows: Sequence[Dict[str, str]]) -> None:
    """Write rows with a fixed column order and ``\\n`` endings."""
    with open(path, "w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(columns),
                                lineterminator="\n", extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            writer.writerow({key: row.get(key, "") for key in columns})


def blind(master: Path, out: Path) -> int:
    """Write a copy with every first-adjudicator answer removed."""
    rows, columns = read(master)
    for row in rows:
        for column in FIRST + SECOND:
            row[column] = ""
    write(out, columns, rows)
    print(f"{len(rows)} row(s) blinded into {out}")
    print("adjudicator 2 cannot see the first decision in this file")
    print(f"  python scripts/label_gold.py --file {out} --second --adjudicator <ID>")
    return 0


def merge(master: Path, second: Path) -> int:
    """Copy the _2 columns from the blinded file back into the master."""
    master_rows, columns = read(master)
    second_rows, _ = read(second)
    index = {tuple(row.get(k, "") for k in KEY): row for row in second_rows}

    merged = mismatch = 0
    for row in master_rows:
        key = tuple(row.get(k, "") for k in KEY)
        other = index.get(key)
        if other is None:
            continue
        if not (other.get("gold_decision_2") or "").strip():
            continue
        for column in SECOND:
            row[column] = other.get(column, "")
        merged += 1
        if ((row.get("gold_decision") or "").strip().lower()
                != (row.get("gold_decision_2") or "").strip().lower()):
            mismatch += 1

    write(master, columns, master_rows)
    print(f"{merged} second decision(s) merged into {master}")
    print(f"{merged - mismatch} agreed, {mismatch} disagreed on accept/withhold")
    return 0


def main(argv=None) -> int:
    """Parse the CLI and run either mode."""
    parser = argparse.ArgumentParser(
        prog="gold_second_pass.py",
        description="Blind a labelling CSV, then merge a second adjudication.")
    parser.add_argument("--blind", nargs=2, metavar=("MASTER", "OUT"))
    parser.add_argument("--merge", nargs=2, metavar=("MASTER", "SECOND"))
    args = parser.parse_args(argv)

    if args.blind:
        return blind(Path(args.blind[0]), Path(args.blind[1]))
    if args.merge:
        return merge(Path(args.merge[0]), Path(args.merge[1]))
    parser.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())