#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""label_gold.py - interactive adjudication of a gold-standard labelling CSV."""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

REGISTRY = PROJECT_ROOT / "vocabularies" / "registry"
CODE_COLUMNS = ("concept_code", "code")
NAME_COLUMNS = ("concept_name", "name")
LABELS = ("accept", "withhold")


def read_rows(path: Path) -> Tuple[List[Dict[str, str]], List[str]]:
    """Every row of a labelling CSV, plus its column order."""
    with open(path, encoding="utf-8", newline="") as handle:
        reader = csv.DictReader(handle)
        columns = list(reader.fieldnames or [])
        return [dict(row) for row in reader], columns


def write_rows(path: Path, columns: Sequence[str],
               rows: Sequence[Dict[str, str]]) -> None:
    """Rewrite the CSV atomically, preserving column order and newlines."""
    temp = path.with_suffix(path.suffix + ".tmp")
    with open(temp, "w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(columns),
                                lineterminator="\n", extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            writer.writerow({key: row.get(key, "") for key in columns})
    temp.replace(path)


def load_concepts(root: Path) -> List[Tuple[str, str, str]]:
    """``(pack, code, name)`` for every concepts.csv under the registry."""
    found: List[Tuple[str, str, str]] = []
    if not root.is_dir():
        return found
    for path in sorted(root.glob("*/concepts.csv")):
        pack = path.parent.name
        with open(path, encoding="utf-8", newline="") as handle:
            reader = csv.DictReader(handle)
            columns = list(reader.fieldnames or [])
            code_column = next((c for c in CODE_COLUMNS if c in columns), None)
            name_column = next((c for c in NAME_COLUMNS if c in columns), None)
            if not code_column or not name_column:
                continue
            for record in reader:
                code = str(record.get(code_column) or "").strip()
                label = str(record.get(name_column) or "").strip()
                if code:
                    found.append((pack, code, label))
    return found


def search(concepts: Sequence[Tuple[str, str, str]], needle: str,
           limit: int = 25) -> List[Tuple[str, str, str]]:
    """Case-folded substring matches over pack, code and name."""
    folded = needle.strip().casefold()
    if not folded:
        return []
    hits = [item for item in concepts
            if folded in item[2].casefold() or folded == item[1].casefold()]
    return hits[:limit]


def _fields(second: bool) -> Tuple[str, str, str]:
    """The three gold columns this adjudicator fills."""
    return (("gold_decision_2", "gold_concept_2", "adjudicator_2") if second
            else ("gold_decision", "gold_concept", "adjudicator"))


def _show(row: Dict[str, str], position: int, total: int) -> None:
    """Print one row as a blind worksheet entry."""
    print()
    print(f"[{position}/{total}] {row.get('field', '')}")
    print(f"  value      : {row.get('source_value', '')}")
    decision = row.get("current_decision", "")
    method = row.get("match_method", "")
    score = row.get("match_score", "")
    print(f"  resolver   : {decision}  ({method} {score})")
    current = row.get("current_concept", "")
    if current:
        print(f"  its answer : {current} {row.get('current_name', '')}")
    options = [row.get(f"candidate_{i}", "") for i in (1, 2, 3)]
    options = [option for option in options if option.strip()]
    if options:
        print(f"  candidates : {' | '.join(options)}")
    weight = row.get("sample_weight", "")
    size = row.get("stratum_size", "")
    if weight:
        print(f"  weight     : {weight} (stratum {size})")


def reset_invalid(rows: List[Dict[str, str]], columns: Sequence[str], path: Path,
                  concepts: Sequence[Tuple[str, str, str]],
                  second: bool = False) -> int:
    """Clear any decision whose concept code names no shipped concept."""
    known = {item[1] for item in concepts}
    decision_key, concept_key, who_key = _fields(second)
    cleared: List[Tuple[str, str, str, str]] = []

    for row in rows:
        decision = (row.get(decision_key) or "").strip().lower()
        code = (row.get(concept_key) or "").strip()
        if not decision:
            continue
        invalid = decision not in LABELS
        if not invalid and decision == "accept" and known and code not in known:
            invalid = True
        if not invalid:
            continue
        cleared.append((str(row.get("field") or ""),
                        str(row.get("source_value") or ""), decision, code))
        row[decision_key] = ""
        row[concept_key] = ""
        row[who_key] = ""

    if cleared:
        write_rows(path, columns, rows)
    for field, value, decision, code in cleared:
        print(f"  cleared {decision!r}/{code!r} on {value!r}  [{field}]")
    print(f"{len(cleared)} invalid decision(s) cleared in {path.name}")
    return 0


def adjudicate(rows: List[Dict[str, str]], columns: Sequence[str], path: Path,
               concepts: Sequence[Tuple[str, str, str]], second: bool,
               initials: str) -> int:
    """Prompt for every unlabelled row, saving after each decision."""
    known = {item[1] for item in concepts}
    decision_key, concept_key, who_key = _fields(second)
    pending = [row for row in rows if not (row.get(decision_key) or "").strip()]
    if not pending:
        print(f"every row already carries {decision_key}; nothing to do")
        return 0
    print(f"{len(pending)} row(s) to label; answers save after each one")

    done = 0
    for position, row in enumerate(pending, start=1):
        _show(row, position, len(pending))
        while True:
            answer = input("  a=accept  w=withhold  c=search  s=skip  q=quit > ").strip().lower()
            if answer in ("q", "quit"):
                write_rows(path, columns, rows)
                print(f"saved {done} decision(s)")
                return 0
            if answer in ("s", "skip"):
                break
            if answer in ("c", "search"):
                needle = input("  search concepts for > ").strip()
                hits = search(concepts, needle)
                for pack, code, name in hits:
                    print(f"    {pack:<12} {code:<10} {name}")
                if not hits:
                    print("    no match in any shipped pack")
                continue
            if answer in ("w", "withhold"):
                row[decision_key] = "withhold"
                row[concept_key] = ""
                row[who_key] = initials
                done += 1
                break
            if answer in ("a", "accept"):
                default = row.get("current_concept", "").strip()
                hint = f" [{default}]" if default else ""
                code = input(f"  gold_concept{hint} > ").strip() or default
                if not code:
                    print("  an accepted row needs a concept code")
                    continue
                if known and code not in known:
                    print(f"  {code!r} is not a concept code in any shipped pack.")
                    print("  use c to search, or w if no concept describes this value")
                    continue
                row[decision_key] = "accept"
                row[concept_key] = code
                row[who_key] = initials
                done += 1
                break
            print("  a, w, c or q")
        write_rows(path, columns, rows)

    write_rows(path, columns, rows)
    print(f"\n{done} decision(s) written to {path}")
    print(f"score with: python scripts/evaluate.py gold-score "
          f"--dir {path.parent}")
    return 0


def main(argv: Optional[List[str]] = None) -> int:
    """Parse the CLI and run one adjudication pass."""
    parser = argparse.ArgumentParser(
        prog="label_gold.py",
        description="Label one gold-standard CSV interactively.")
    parser.add_argument("--file", required=True, type=Path)
    parser.add_argument("--adjudicator", default="A", help="your initials")
    parser.add_argument("--second", action="store_true",
                        help="fill the second-adjudicator columns")
    parser.add_argument("--reset-invalid", action="store_true",
                        help="clear decisions whose concept code names no concept")
    parser.add_argument("--list-concepts", default=None,
                        help="search the shipped packs and exit")
    args = parser.parse_args(argv)

    concepts = load_concepts(REGISTRY)
    print(f"{len(concepts)} concept(s) loaded from {REGISTRY}")
    if args.list_concepts:
        for pack, code, name in search(concepts, args.list_concepts, limit=200):
            print(f"  {pack:<12} {code:<10} {name}")
        return 0

    if not args.file.is_file():
        print(f"no such file: {args.file}", file=sys.stderr)
        return 2
    rows, columns = read_rows(args.file)
    if args.reset_invalid:
        return reset_invalid(rows, columns, args.file, concepts, args.second)
    return adjudicate(rows, columns, args.file, concepts, args.second,
                      args.adjudicator)


if __name__ == "__main__":
    raise SystemExit(main())