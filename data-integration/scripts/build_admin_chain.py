#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Materialise the GADM admin chain into dim_location, without a full rebuild."""

from __future__ import annotations

import argparse
import json
import logging
import sys
from pathlib import Path
from typing import List, Optional

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

import yaml

from utilities.admin_chain import run

logger = logging.getLogger("build_admin_chain")


def boundary_path(config_path: Path) -> Optional[str]:
    """`core.admin_boundaries.path`, resolved against the project root."""
    document = yaml.safe_load(config_path.read_text(encoding="utf-8")) or {}
    raw = ((document.get("core") or {}).get("admin_boundaries") or {}).get("path")
    if not raw:
        return None
    candidate = Path(str(raw))
    return str(candidate if candidate.is_absolute() else PROJECT_ROOT / candidate)


def main(argv: Optional[List[str]] = None) -> int:
    """Build the chain and report what changed."""
    parser = argparse.ArgumentParser(
        prog="build_admin_chain.py",
        description="Create the admin0-admin1-admin2-admin3 chain in dim_location.")
    parser.add_argument("--config", default="base_config.yaml")
    parser.add_argument("--boundary", default=None,
                        help="GADM .gpkg; overrides core.admin_boundaries.path")
    parser.add_argument("--levels", default="0,1,2,3")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--json", default=None, help="write the stats here")
    args = parser.parse_args(argv)

    logging.basicConfig(level=logging.INFO, stream=sys.stdout,
                        format="%(asctime)s - %(name)s - %(levelname)s - %(message)s")

    path = args.boundary or boundary_path(PROJECT_ROOT / args.config)
    if not path or not Path(path).is_file():
        logger.error("no boundary file: set core.admin_boundaries.path or pass "
                     "--boundary (got %r)", path)
        return 2

    levels = [int(part) for part in str(args.levels).split(",") if part.strip()]
    stats = run(path, levels=levels, dry_run=args.dry_run)

    if stats.get("error"):
        logger.error("%s", stats["error"])
        return 1

    logger.info("chain: %d created, %d adopted, %d updated, %d unchanged, "
                "%d unit(s) without a parent row", stats.get("created", 0),
                stats.get("adopted", 0), stats.get("updated", 0),
                stats.get("unchanged", 0), stats.get("missing_parent", 0))
    stranded = stats.get("stranded") or {}
    logger.info("stranded: %d parented location(s) never reach a country%s",
                stranded.get("stranded", 0),
                f"; samples {stranded.get('samples')}"
                if stranded.get("samples") else "")
    for level, entry in sorted((stats.get("levels") or {}).items()):
        logger.info("  %-7s %5d unit(s)  created %5d  adopted %4d  updated %4d  "
                    "unchanged %5d", level, entry["rows"], entry["created"],
                    entry["adopted"], entry["updated"], entry["unchanged"])

    if args.json:
        target = Path(args.json)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(stats, indent=2, sort_keys=True) + "\n",
                          encoding="utf-8")
        logger.info("stats written to %s", target)

    if not args.dry_run and stranded.get("stranded"):
        logger.warning(
            "the chain is built but %d location(s) are still stranded. They are "
            "parented to a row that is not in the chain; re-run consolidation so "
            "A6b and the grid pass re-parent them: "
            "python main.py --config base_config.yaml --skip-ingest",
            stranded["stranded"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())