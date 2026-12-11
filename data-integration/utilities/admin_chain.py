# -*- coding: utf-8 -*-
"""Materialise the GADM hierarchy into dim_location so parent GIDs exist."""
# resolve_parent_locations links a place to its parent by finding that GID as a
# row, so the rows must exist first. One row per GADM unit, chained
# admin0 -> admin1 -> admin2 -> admin3, idempotent across runs.

from __future__ import annotations

import logging
from typing import Any, Dict, List, Optional, Sequence

import geopandas as gpd
import pandas as pd
from sqlalchemy import text

logger = logging.getLogger(__name__)

BOUNDARY_ORIGIN = "boundary"
BOUNDARY_CLASS = "boundary"
BOUNDARY_VOCABULARY = "gadm@4.1"
LAYER_TEMPLATE = "ADM_ADM_{level}"
ADMIN_LEVEL_TEMPLATE = "admin{level}"
FLOAT_TOLERANCE = 1e-6
CHAIN_DEPTH_LIMIT = 8


def parent_gid(gid: Any) -> Optional[str]:
    """The GADM GID one level above ``gid``, or None for a country."""
    text_value = str(gid or "").strip()
    if not text_value or "." not in text_value:
        return None
    head, _, _ = text_value.rpartition(".")
    suffix = text_value.rpartition("_")[2]
    return f"{head}_{suffix}" if "." in head else head


def country_iso2(alpha3: Any) -> str:
    """ISO 3166-1 alpha-2 for the country field of a GID."""
    code = str(alpha3 or "").strip().upper()
    if len(code) <= 2:
        return code
    try:
        from utilities.consolidation import _canonical_country
        iso2, _label = _canonical_country(code)
        return iso2 or code[:2]
    except Exception:  # noqa: BLE001
        return code[:2]


def _row_for(session, code: Optional[str]) -> Optional[Dict[str, Any]]:
    """The dim_location row whose ``location_code`` is ``code``, or None."""
    if not code:
        return None
    row = session.execute(text(
        "SELECT location_id, name, admin_level, location_class, standard_code, "
        "       concept_id, parent_location_id, centroid_lat, centroid_lon, "
        "       country_code, country_name, origin "
        "FROM dim_location WHERE location_code = :code"), {"code": code}).fetchone()
    return None if row is None else dict(row._mapping)


def _adopt_country_root(session, iso2: str) -> Optional[int]:
    """An existing country-level row for ``iso2`` that the chain should own."""
    # A source row already represents Kenya. Adopting it keeps one admin0 per
    # country; inserting a second root double-counts every chain beneath it.
    if not iso2:
        return None
    row = session.execute(text(
        "SELECT location_id FROM dim_location "
        "WHERE UPPER(TRIM(COALESCE(country_code, ''))) = :c "
        "  AND LOWER(TRIM(COALESCE(admin_level, ''))) IN ('country', 'admin0') "
        "ORDER BY location_id LIMIT 1"),
        {"c": str(iso2).strip().upper()}).fetchone()
    return None if row is None else int(row[0])


def _concept_for(session, code: str, vocabulary: str) -> Optional[int]:
    """The dim_concept id for one vocabulary code, or None when not loaded."""
    row = session.execute(text(
        "SELECT concept_id FROM dim_concept WHERE vocabulary_id = :v "
        "AND concept_code = :c LIMIT 1"), {"v": vocabulary, "c": code}).fetchone()
    return None if row is None else int(row[0])


def _same_number(stored: Any, wanted: Any) -> bool:
    """Float equality within tolerance, with None meaning None."""
    if stored is None or wanted is None:
        return stored is None and wanted is None
    return abs(float(stored) - float(wanted)) <= FLOAT_TOLERANCE


def _differs(existing: Dict[str, Any], values: Dict[str, Any]) -> bool:
    """Whether a stored row differs from the values read from GADM."""
    for field in ("name", "admin_level", "location_class", "standard_code",
                  "concept_id", "country_code", "country_name"):
        if existing.get(field) != values.get(field):
            return True
    if int(existing.get("parent_location_id") or 0) != int(
            values.get("parent_location_id") or 0):
        return True
    return not (_same_number(existing.get("centroid_lat"), values.get("centroid_lat"))
                and _same_number(existing.get("centroid_lon"),
                                 values.get("centroid_lon")))


def _write(session, values: Dict[str, Any], location_id: Optional[int],
           rewrite_code: bool = False) -> int:
    """Insert one boundary row, or rewrite an existing one. Returns the id."""
    if location_id is None:
        session.execute(text(
            f"INSERT INTO dim_location ({', '.join(values)}) "
            f"VALUES ({', '.join(':' + k for k in values)})"), values)
        row = session.execute(text(
            "SELECT location_id FROM dim_location WHERE location_code = :code"),
            {"code": values["location_code"]}).fetchone()
        return 0 if row is None else int(row[0])

    # rewrite_code is what makes adoption of a source row possible: without it the
    # row keeps its old code and the next run inserts a duplicate beside it.
    payload = {key: value for key, value in values.items()
               if rewrite_code or key != "location_code"}
    payload["location_id"] = int(location_id)
    assignments = ", ".join(f"{key} = :{key}" for key in payload
                            if key != "location_id")
    session.execute(text(
        f"UPDATE dim_location SET {assignments} WHERE location_id = :location_id"),
        payload)
    return int(location_id)


def build_admin_chain(session, path: Any, *,
                      vocabulary: str = BOUNDARY_VOCABULARY,
                      levels: Sequence[int] = (0, 1, 2, 3),
                      dry_run: bool = False) -> Dict[str, Any]:
    """Create one dim_location row per GADM unit, chained by parent_location_id."""
    frames = read_boundaries(path, levels=tuple(sorted(set(int(l) for l in levels))))
    stats: Dict[str, Any] = {"created": 0, "updated": 0, "unchanged": 0,
                             "adopted": 0, "levels": {}, "missing_parent": 0,
                             "dry_run": bool(dry_run)}
    if not frames:
        stats["error"] = f"no GADM layer readable from {path}"
        return stats

    from utilities.consolidation import _country_name_for

    for level in sorted(frames):
        created = updated = unchanged = adopted = missing = 0
        for record in frames[level].itertuples(index=False):
            parent = _row_for(session, record.parent_gid)
            if record.parent_gid and parent is None:
                missing += 1
            values = {
                "name": record.name,
                "location_code": record.gid,
                "centroid_lat": None if record.lat != record.lat else float(record.lat),
                "centroid_lon": None if record.lon != record.lon else float(record.lon),
                "country_code": record.country_code,
                "country_name": _country_name_for(record.country_code),
                "admin_level": ADMIN_LEVEL_TEMPLATE.format(level=level),
                "location_class": BOUNDARY_CLASS,
                "standard_code": record.gid,
                "concept_id": _concept_for(session, record.gid, vocabulary),
                "parent_location_id": None if parent is None else int(parent["location_id"]),
                "origin": BOUNDARY_ORIGIN,
            }
            existing = _row_for(session, record.gid)
            if existing is None:
                adopted_id = (_adopt_country_root(session, record.country_code)
                              if level == 0 else None)
                if adopted_id is not None:
                    if not dry_run:
                        _write(session, values, adopted_id, rewrite_code=True)
                    adopted += 1
                    continue
                if not dry_run:
                    _write(session, values, None)
                created += 1
            elif str(existing.get("origin") or "").lower() != BOUNDARY_ORIGIN:
                # A source row already owns this code: same identifier, corrected
                # level, class and parent chain, rewritten in place.
                if not dry_run:
                    _write(session, values, int(existing["location_id"]),
                           rewrite_code=True)
                adopted += 1
            elif _differs(existing, values):
                if not dry_run:
                    _write(session, values, int(existing["location_id"]))
                updated += 1
            else:
                unchanged += 1
        key = ADMIN_LEVEL_TEMPLATE.format(level=level)
        stats["levels"][key] = {"rows": int(len(frames[level])), "created": created,
                                "updated": updated, "unchanged": unchanged,
                                "adopted": adopted, "missing_parent": missing}
        stats["created"] += created
        stats["updated"] += updated
        stats["unchanged"] += unchanged
        stats["adopted"] += adopted
        stats["missing_parent"] += missing
        logger.info("  chain %-7s %5d unit(s): %5d created, %4d updated, "
                    "%4d adopted, %5d unchanged, %d without a parent row",
                    key, len(frames[level]), created, updated, adopted, unchanged,
                    missing)
    return stats


def find_stranded(session, limit: int = 10) -> Dict[str, Any]:
    """Parented rows whose chain never reaches a country, with samples."""
    walk = f"""
        WITH RECURSIVE up(origin, node, level, depth) AS (
            SELECT d.location_id, d.parent_location_id, p.admin_level, 1
            FROM dim_location d
            JOIN dim_location p ON p.location_id = d.parent_location_id
            UNION ALL
            SELECT u.origin, p.parent_location_id, p.admin_level, u.depth + 1
            FROM up u
            JOIN dim_location p ON p.location_id = u.node
            WHERE u.depth < {CHAIN_DEPTH_LIMIT} AND u.node IS NOT NULL
        )
    """
    rooted = session.execute(text(walk + """
        SELECT DISTINCT origin FROM up WHERE level IN ('admin0', 'country')
    """)).fetchall()
    rooted_ids = {int(row[0]) for row in rooted}
    reached = {int(row[0]) for row in session.execute(text(walk + (
        "SELECT DISTINCT origin FROM up"))).fetchall()}
    stranded = sorted(reached - rooted_ids)
    return {"stranded": len(stranded), "samples": stranded[:max(0, int(limit))]}


def run(path: Any, *, vocabulary: str = BOUNDARY_VOCABULARY,
        levels: Sequence[int] = (0, 1, 2, 3), dry_run: bool = False,
        session=None) -> Dict[str, Any]:
    """Build the chain, commit when this call owns the session, report stranded rows."""
    own = session is None
    if own:
        from database.session import SessionLocal
        session = SessionLocal()
    try:
        stats = build_admin_chain(session, path, vocabulary=vocabulary,
                                  levels=levels, dry_run=dry_run)
        if stats.get("error"):
            return stats
        if not dry_run:
            session.commit()
        stats["stranded"] = find_stranded(session)
        return stats
    finally:
        if own:
            session.close()


def read_boundaries(path: Any, levels: Sequence[int] = (0, 1, 2, 3)
                    ) -> Dict[int, pd.DataFrame]:
    """GADM units per level, with gid, name, parent_gid, country and centroid."""
    out: Dict[int, pd.DataFrame] = {}
    for level in levels:
        try:
            frame = gpd.read_file(str(path), layer=LAYER_TEMPLATE.format(level=level))
        except Exception as exc:  # noqa: BLE001
            logger.warning("cannot read GADM level %d from %s: %s", level, path, exc)
            continue
        gid_column = f"GID_{level}"
        if gid_column not in frame.columns:
            logger.warning("GADM level %d has no %s; layer skipped (columns: %s)",
                           level, gid_column, sorted(frame.columns)[:8])
            continue
        # GADM 4.x names a country in COUNTRY, not NAME_0: requiring NAME_<level>
        # dropped level 0 and left every admin1 unit without a parent.
        name_column = next((c for c in (f"NAME_{level}", "COUNTRY", "NAME")
                            if c in frame.columns), gid_column)
        if frame.crs is not None and str(frame.crs) != "EPSG:4326":
            frame = frame.to_crs(4326)
        gids = frame[gid_column].astype(str).str.strip()
        points = frame.geometry.representative_point()
        out[level] = pd.DataFrame({
            "gid": gids.to_numpy(),
            "name": frame[name_column].astype(str).str.strip().to_numpy(),
            "parent_gid": [parent_gid(gid) for gid in gids],
            "country_code": [country_iso2(gid.split(".")[0]) for gid in gids],
            "lat": points.y.to_numpy(),
            "lon": points.x.to_numpy(),
        })
        logger.info("  GADM level %d: %d unit(s) from %r (name %r)", level,
                    len(out[level]), LAYER_TEMPLATE.format(level=level),
                    name_column)
    return out


__all__ = ["BOUNDARY_CLASS", "BOUNDARY_ORIGIN", "build_admin_chain",
           "country_iso2", "find_stranded", "parent_gid", "read_boundaries",
           "run"]