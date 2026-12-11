# -*- coding: utf-8 -*-
"""Gold-standard sampling and scoring for the vocabulary resolution ladder."""

from __future__ import annotations

import csv
import json
import logging
import random
from collections import Counter, defaultdict
from datetime import datetime
from pathlib import Path
from sqlalchemy import inspect, text
from typing import Any, Dict, Iterable, List, Mapping, Optional, Sequence, Tuple

from sqlalchemy import text

logger = logging.getLogger(__name__)

LEDGER_TABLE = "fact_concept_map"
CONCEPT_TABLE = "dim_concept"

DEFAULT_PER_STRATUM = 30
DEFAULT_PRECISION_FLOOR = 0.95
SUMMARY_NAME = "gold_summary.json"
SUMMARY_MARKDOWN = "gold_summary.md"
README_NAME = "README.txt"

LABEL_ACCEPT = "accept"
LABEL_WITHHOLD = "withhold"
LABELS = (LABEL_ACCEPT, LABEL_WITHHOLD)

GOLD_COLUMNS: Tuple[str, ...] = (
    "field", "source_value", "current_decision", "current_concept",
    "current_name", "match_method", "match_score", "candidate_1",
    "candidate_2", "candidate_3", "stratum_size", "sample_weight",
    "gold_decision", "gold_concept", "adjudicator",
    "gold_decision_2", "gold_concept_2", "adjudicator_2", "notes",
)

README_TEXT = """Gold-standard labelling
=======================

Fill in, for every row:

  gold_decision   accept | withhold
                  accept   = a vocabulary concept correctly describes this value
                  withhold = no concept in the pack describes it

  gold_concept    the concept_code that is correct; required when accept.
                  Copy it from current_concept or candidate_1..3, or read the
                  pack's concepts.csv.

  adjudicator     your initials

Reading the result: a row marked accept whose current_decision was not
auto_accepted is a match the system MISSED. A row marked withhold whose
current_decision was auto_accepted is a match it INVENTED.

A second adjudicator fills gold_decision_2 / gold_concept_2 / adjudicator_2 on
the agreed overlap. Cohen's kappa is computed on those rows only.

Do not edit stratum_size or sample_weight: they scale each row back to the
population the sample was drawn from.

Score with:
  python scripts/evaluate.py gold-score --dir outputs/evaluation/gold
"""


def _text(value: Any) -> str:
    """A cell as a stripped string, '' for None."""
    return "" if value is None else str(value).strip()


def _weight(row: Mapping[str, Any]) -> float:
    """A row's sampling weight, 1.0 when absent or unusable."""
    try:
        weight = float(_text(row.get("sample_weight")) or 1.0)
    except (TypeError, ValueError):
        return 1.0
    return weight if weight > 0 else 1.0


def _governed_pairs(session,
                    fields: Optional[Iterable[str]] = None) -> List[Tuple[str, str]]:
    """The (table, column) pairs the ledger holds decisions for."""
    wanted: Optional[set] = None
    if fields:
        wanted = set()
        for field in fields:
            table, _, column = str(field).partition(".")
            if table.strip() and column.strip():
                wanted.add((table.strip(), column.strip()))
    try:
        rows = session.execute(text(
            f"SELECT source_table, source_column FROM {LEDGER_TABLE} "
            "GROUP BY source_table, source_column ORDER BY 1, 2")).fetchall()
    except Exception as exc:
        logger.error("cannot read %s: %s", LEDGER_TABLE, exc)
        return []
    pairs = [(_text(a), _text(b)) for a, b in rows]
    return [pair for pair in pairs if wanted is None or pair in wanted]


def _table_exists(session, table: str) -> bool:
    """Whether ``table`` is present in the connected schema."""
    try:
        names = {str(name).lower()
                 for name in inspect(session.get_bind()).get_table_names()}
    except Exception as exc:  # noqa: BLE001
        logger.debug("could not list tables: %s", exc)
        return False
    return table.lower() in names


def _has_column(session, table: str, column: str) -> bool:
    """Whether ``table.column`` exists, so an older schema still runs."""
    try:
        return column in {c["name"] for c in
                          inspect(session.get_bind()).get_columns(table)}
    except Exception as exc:  # noqa: BLE001
        logger.debug("could not inspect %s: %s", table, exc)
        return False


def _candidates_sql(session) -> str:
    """SQL for the candidates blob, or ``NULL`` when no store carries it."""
    # fact_concept_map holds the decision, not the evidence for it. The blob is
    # in fact_resolution_log, one row per run, so the newest is the current one.
    if _has_column(session, LEDGER_TABLE, "candidates"):
        return "m.candidates"
    if not _table_exists(session, "fact_resolution_log"):
        logger.warning("no candidates store: labelling CSVs will carry no "
                       "alternatives; run `alembic upgrade head`")
        return "NULL"
    return ("(SELECT l.candidates FROM fact_resolution_log l "
            " WHERE l.source_table = m.source_table "
            "   AND l.source_column = m.source_column "
            "   AND l.source_value = m.source_value "
            " ORDER BY l.resolved_at DESC, l.log_id DESC LIMIT 1)")


def _ledger_rows(session, table: str, column: str) -> List[Dict[str, Any]]:
    """Every recorded decision for one field, ordered by raw value."""
    candidates_sql = _candidates_sql(session)
    try:
        rows = session.execute(text(
            "SELECT m.source_value, m.decision, m.concept_code, m.vocabulary_id, "
            "       m.match_method, m.match_score, "
            f"       {candidates_sql} AS candidates "
            f"FROM {LEDGER_TABLE} m "
            "WHERE m.source_table = :t AND m.source_column = :c "
            "ORDER BY m.source_value"), {"t": table, "c": column}).fetchall()
    except Exception as exc:  # noqa: BLE001
        logger.error("cannot read %s.%s: %s", table, column, exc)
        return []
    out: List[Dict[str, Any]] = []
    for value, decision, code, vocabulary, method, score, candidates in rows:
        out.append({
            "source_value": _text(value),
            "decision": _text(decision) or "(none)",
            "concept_code": _text(code),
            "vocabulary_id": _text(vocabulary),
            "match_method": _text(method),
            "match_score": "" if score is None else f"{float(score):.4f}",
            "candidates": candidates,
        })
    return out
    

def _concept_names(session, keys: Iterable[Tuple[str, str]],
                   chunk: int = 500) -> Dict[Tuple[str, str], str]:
    """(vocabulary_id, concept_code) -> name, one query per vocabulary."""
    wanted: Dict[str, set] = defaultdict(set)
    for vocabulary, code in keys:
        if vocabulary and code:
            wanted[vocabulary].add(code)

    names: Dict[Tuple[str, str], str] = {}
    for vocabulary in sorted(wanted):
        codes = sorted(wanted[vocabulary])
        for start in range(0, len(codes), chunk):
            block = codes[start:start + chunk]
            placeholders = ", ".join(f":c{i}" for i in range(len(block)))
            params: Dict[str, Any] = {f"c{i}": code for i, code in enumerate(block)}
            params["v"] = vocabulary
            try:
                fetched = session.execute(text(
                    f"SELECT concept_code, concept_name FROM {CONCEPT_TABLE} "
                    f"WHERE vocabulary_id = :v AND concept_code IN ({placeholders})"),
                    params).fetchall()
            except Exception as exc:
                logger.debug("concept lookup failed for %s: %s", vocabulary, exc)
                continue
            for code, name in fetched:
                names[(vocabulary, _text(code))] = _text(name)
    return names


def _candidates(payload: Any) -> List[Tuple[str, str]]:
    """Up to three (code, name) pairs from a stored candidates blob."""
    if not payload:
        return []
    try:
        parsed = json.loads(payload) if isinstance(payload, str) else payload
    except (TypeError, ValueError):
        return []
    out: List[Tuple[str, str]] = []
    for item in parsed if isinstance(parsed, list) else []:
        if isinstance(item, dict):
            code = _text(item.get("concept_code") or item.get("code"))
            name = _text(item.get("concept_name") or item.get("name"))
            if code:
                out.append((code, name))
        elif item:
            out.append((_text(item), ""))
    return out[:3]


def _stratified(rows: Sequence[Mapping[str, Any]], per_stratum: int, seed: int,
                field: str) -> List[Dict[str, Any]]:
    """At most ``per_stratum`` rows from each decision, weighted back to its size."""
    buckets: Dict[str, List[Mapping[str, Any]]] = defaultdict(list)
    for row in rows:
        buckets[row["decision"]].append(row)

    sample: List[Dict[str, Any]] = []
    for stratum in sorted(buckets):
        bucket = buckets[stratum]
        if len(bucket) <= per_stratum:
            picked = list(bucket)
        else:
            picked = random.Random(f"{seed}:{field}:{stratum}").sample(
                list(bucket), per_stratum)
        weight = len(bucket) / len(picked)
        for row in sorted(picked, key=lambda item: item["source_value"]):
            entry = dict(row)
            entry["stratum_size"] = len(bucket)
            entry["sample_weight"] = round(weight, 6)
            sample.append(entry)
    return sample


def _labelling_row(field: str, row: Mapping[str, Any],
                   names: Mapping[Tuple[str, str], str]) -> Dict[str, Any]:
    """One labelling-CSV row, with the gold columns left blank."""
    options = _candidates(row.get("candidates"))
    record: Dict[str, Any] = {
        "field": field,
        "source_value": row["source_value"],
        "current_decision": row["decision"],
        "current_concept": row["concept_code"],
        "current_name": names.get((row["vocabulary_id"], row["concept_code"]), ""),
        "match_method": row["match_method"],
        "match_score": row["match_score"],
        "stratum_size": row["stratum_size"],
        "sample_weight": row["sample_weight"],
    }
    for index in range(3):
        code, name = options[index] if index < len(options) else ("", "")
        record[f"candidate_{index + 1}"] = f"{code} {name}".strip()
    return record


def _write_rows(path: Path, records: Sequence[Mapping[str, Any]]) -> Path:
    """Write labelling rows with a fixed column order and ``\\n`` endings."""
    with open(path, "w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(GOLD_COLUMNS),
                                lineterminator="\n", extrasaction="ignore")
        writer.writeheader()
        for record in records:
            writer.writerow({key: record.get(key, "") for key in GOLD_COLUMNS})
    return path


def _read_rows(path: Path) -> List[Dict[str, Any]]:
    """Every row of one labelling CSV, as dicts."""
    with open(path, encoding="utf-8", newline="") as handle:
        return [dict(row) for row in csv.DictReader(handle)]


def export_labelling(session, out_dir: Any, *,
                     per_stratum: int = DEFAULT_PER_STRATUM,
                     seed: int = 42,
                     fields: Optional[Iterable[str]] = None) -> Dict[str, Any]:
    """Write one stratified labelling CSV per governed field."""
    target = Path(str(out_dir))
    target.mkdir(parents=True, exist_ok=True)

    pairs = _governed_pairs(session, fields)
    if not pairs:
        logger.warning("%s holds no decision; nothing to sample", LEDGER_TABLE)
        return {"fields": {}, "files": [], "rows": 0}

    wanted = max(1, int(per_stratum))
    files: List[str] = []
    report: Dict[str, Any] = {}
    total = 0

    for table, column in pairs:
        field = f"{table}.{column}"
        rows = _ledger_rows(session, table, column)
        if not rows:
            continue
        sample = _stratified(rows, wanted, seed, field)
        names = _concept_names(
            session,
            [(row["vocabulary_id"], row["concept_code"]) for row in sample
             if row["concept_code"]])
        records = [_labelling_row(field, row, names) for row in sample]
        path = _write_rows(target / f"labelling_{table}__{column}.csv", records)
        files.append(str(path))
        total += len(records)
        report[field] = {
            "file": str(path),
            "sampled": len(records),
            "strata": dict(sorted(Counter(
                row["decision"] for row in rows).items())),
        }
        logger.info("%-46s %5d sampled of %d distinct value(s)",
                    field, len(records), len(rows))

    (target / README_NAME).write_text(README_TEXT, encoding="utf-8")
    return {"fields": report, "files": files, "rows": total}


def _kappa(pairs: Sequence[Tuple[str, str]]) -> Optional[float]:
    """Cohen's kappa for two adjudicators over identical rows."""
    if len(pairs) < 2:
        return None
    labels = sorted({first for first, _ in pairs} | {second for _, second in pairs})
    index = {label: position for position, label in enumerate(labels)}
    matrix = [[0] * len(labels) for _ in labels]
    for first, second in pairs:
        matrix[index[first]][index[second]] += 1
    total = len(pairs)
    observed = sum(matrix[i][i] for i in range(len(labels))) / total
    rows = [sum(row) for row in matrix]
    columns = [sum(column) for column in zip(*matrix)]
    expected = sum(r * c for r, c in zip(rows, columns)) / (total * total)
    if expected >= 1.0:
        return 1.0
    return round((observed - expected) / (1.0 - expected), 4)


def _field_metrics(field: str, sampled: Sequence[Mapping[str, Any]],
                   labelled: Sequence[Mapping[str, Any]]) -> Dict[str, Any]:
    """Weighted precision, recall and agreement for one field's labels."""
    counts: Counter = Counter()
    weights: Counter = Counter()
    agreements: List[Tuple[str, str]] = []

    for row in labelled:
        weight = _weight(row)
        accepted = _text(row.get("current_decision")) == "auto_accepted"
        gold = _text(row.get("gold_decision")).lower()
        current = _text(row.get("current_concept"))
        target = _text(row.get("gold_concept"))

        if gold == LABEL_ACCEPT:
            if accepted and not target:
                kind = "unlabelled_concept"
            elif accepted and target == current:
                kind = "true_positive"
            elif accepted:
                kind = "wrong_concept"
            else:
                kind = "false_negative"
        elif gold == LABEL_WITHHOLD:
            kind = "false_positive" if accepted else "true_negative"
        else:
            continue

        counts[kind] += 1
        weights[kind] += weight

        second = _text(row.get("gold_decision_2")).lower()
        if second in LABELS:
            agreements.append((
                f"{gold}|{target if gold == LABEL_ACCEPT else ''}",
                f"{second}|{_text(row.get('gold_concept_2')) if second == LABEL_ACCEPT else ''}",
            ))

    asserted = (weights["true_positive"] + weights["wrong_concept"]
                + weights["false_positive"])
    expected = (weights["true_positive"] + weights["wrong_concept"]
                + weights["false_negative"])
    withheld = weights["true_negative"] + weights["false_positive"]

    return {
        "field": field,
        "sampled": len(sampled),
        "labelled": len(labelled),
        "coverage": round(len(labelled) / len(sampled), 4) if sampled else None,
        "counts": dict(sorted(counts.items())),
        "precision": (round(weights["true_positive"] / asserted, 6)
                      if asserted else None),
        "wrong_concept_rate": (round(weights["wrong_concept"] / asserted, 6)
                               if asserted else None),
        "recall": (round(weights["true_positive"] / expected, 6)
                   if expected else None),
        "withhold_precision": (round(weights["true_negative"] / withheld, 6)
                               if withheld else None),
        "kappa": _kappa(agreements),
        "kappa_pairs": len(agreements),
        "weighted_labelled": round(sum(weights.values()), 2),
    }


def score_labelling(directory: Any, *,
                    precision_floor: float = DEFAULT_PRECISION_FLOOR
                    ) -> Dict[str, Any]:
    """Score every ``labelling_*.csv`` in a directory against its gold labels."""
    target = Path(str(directory))
    files = sorted(target.glob("labelling_*.csv"))
    if not files:
        raise FileNotFoundError(f"no labelling_*.csv under {target}")

    per_field: List[Dict[str, Any]] = []
    all_sampled: List[Dict[str, Any]] = []
    all_labelled: List[Dict[str, Any]] = []

    for path in files:
        rows = _read_rows(path)
        field = (_text(rows[0].get("field")) if rows else "") or path.stem
        labelled = [row for row in rows if _text(row.get("gold_decision"))]
        entry = _field_metrics(field, rows, labelled)
        entry["file"] = str(path)
        per_field.append(entry)
        all_sampled.extend(rows)
        all_labelled.extend(labelled)

    return {
        "generated_at": datetime.utcnow().isoformat(timespec="seconds"),
        "precision_floor": float(precision_floor),
        "labels": list(LABELS),
        "fields": per_field,
        "overall": _field_metrics("(all fields)", all_sampled, all_labelled),
    }


def failing_fields(summary: Mapping[str, Any]) -> List[str]:
    """Fields whose measured precision is below the declared floor."""
    floor = float(summary.get("precision_floor") or DEFAULT_PRECISION_FLOOR)
    return [entry["field"] for entry in summary.get("fields") or []
            if entry.get("precision") is not None
            and float(entry["precision"]) < floor]


def _render_markdown(summary: Mapping[str, Any]) -> str:
    """The gold-standard table, as the paper's fidelity table."""
    overall = summary.get("overall") or {}
    lines = [
        "# Gold-standard fidelity",
        "",
        f"generated: {summary.get('generated_at')}",
        "",
        f"precision floor: {summary.get('precision_floor')}",
        "",
        "| field | sampled | labelled | coverage | precision | recall "
        "| wrong concept | withhold precision | kappa (n) |",
        "|---|---|---|---|---|---|---|---|---|",
    ]
    for entry in list(summary.get("fields") or []) + [overall]:
        lines.append(
            f"| {entry.get('field')} | {entry.get('sampled')} "
            f"| {entry.get('labelled')} | {entry.get('coverage')} "
            f"| {entry.get('precision')} | {entry.get('recall')} "
            f"| {entry.get('wrong_concept_rate')} "
            f"| {entry.get('withhold_precision')} "
            f"| {entry.get('kappa')} ({entry.get('kappa_pairs')}) |")
    lines.append("")
    return "\n".join(lines)


def write_summary(summary: Mapping[str, Any], out_dir: Any) -> Dict[str, str]:
    """Write the gold-standard summary as JSON and Markdown."""
    target = Path(str(out_dir))
    target.mkdir(parents=True, exist_ok=True)
    json_path = target / SUMMARY_NAME
    json_path.write_text(
        json.dumps(dict(summary), indent=2, sort_keys=True) + "\n", encoding="utf-8")
    markdown_path = target / SUMMARY_MARKDOWN
    markdown_path.write_text(_render_markdown(summary), encoding="utf-8")
    return {"json": str(json_path), "markdown": str(markdown_path)}


__all__ = [
    "DEFAULT_PER_STRATUM", "DEFAULT_PRECISION_FLOOR", "GOLD_COLUMNS",
    "LABEL_ACCEPT", "LABEL_WITHHOLD", "LABELS", "README_NAME", "SUMMARY_NAME",
    "export_labelling", "failing_fields", "score_labelling", "write_summary",
]