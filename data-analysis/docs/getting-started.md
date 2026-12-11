# Getting started

## Prerequisites

| Requirement | Version | Notes |
|---|---|---|
| R | >= 4.3 | `renv` will refuse older versions. |
| The CDM database | any | Produced by `data-integration`. Must exist before the pipeline runs. |
| `targets` | >= 1.5 | Installed automatically by `renv::restore()`. |
| Quarto | >= 1.4 | Optional. Only needed to render the reports. |
| Rtools / Xcode CLT / `build-essential` | latest | Required by `renv::restore()` for compiled packages (`RPostgres`, `RSQLite`, `TMB`, `xml2`). |

The R side is read-only: it never writes to `vbd_cdm.db`. If the
database doesn't exist yet, run the Python ingestion pipeline first:

```bash
cd ../data-integration
python main.py --config base_config.yaml
```

---

## Install

```r
renv::restore()
renv::status()
```

`renv::restore()` installs into a project-local library at
`renv/library/`. Nothing is written to your system R library.

If `renv::restore()` fails, see
[Troubleshooting → `renv::restore()` fails](troubleshooting.md#renvrestore-fails).

---

## Verify the database is visible

```r
source("R/config.R")
source("R/db.R")

db <- resolve_database(read_db_block())
print(db)

con <- cdm_connect(db$db_path, db$db_url)
DBI::dbListTables(con)
DBI::dbDisconnect(con)
```

Twenty-two tables plus `alembic_version`. If `cdm_connect()` errors with
`Database not found at '...'`, the `sqlite.db_path` under `database:` points
somewhere that doesn't exist. It is resolved relative to the project root via
`here::here()`, **not** the working directory.

### Row-count sanity check

```r
con <- cdm_connect(db$db_path, db$db_url)

DBI::dbGetQuery(con, "
  SELECT 'vectors'          AS tbl, COUNT(*) AS n FROM fact_vector_observation
  UNION ALL SELECT 'environment',           COUNT(*)  FROM fact_environment
  UNION ALL SELECT 'resistance',            COUNT(*)  FROM fact_insecticide_resistance
  UNION ALL SELECT 'bionomics',             COUNT(*)  FROM fact_bionomics
  UNION ALL SELECT 'burden',                COUNT(*)  FROM fact_disease_burden
  UNION ALL SELECT 'cases',                 COUNT(*)  FROM fact_disease_case
  UNION ALL SELECT 'interventions',         COUNT(*)  FROM fact_intervention
")
```

`cases` and `interventions` are **allowed** to be zero, and both are zero in
the reference configuration. The pipeline is vector-centred and runs anyway.
`vectors` and `environment` are not allowed to be zero; the
`vectors_validated` and `environment_validated` targets abort if they are.

### Placeable coverage

Worth running once, because it determines what any spatial analysis can
reach:

```r
con <- cdm_connect(db$db_path, db$db_url)
DBI::dbGetQuery(con, "
  SELECT 'resistance' AS tbl, COUNT(*) AS rows,
         SUM(l.parent_location_id IS NULL) AS unplaceable
  FROM fact_insecticide_resistance r
  JOIN dim_location l ON r.location_id = l.location_id
")
DBI::dbDisconnect(con)
```

An unplaceable row has no administrative parent, so no study-area query can
return it. In the reference build 80.1% of resistance assays are
unplaceable. If your count is high, the study-area figures are drawn from a
much smaller denominator than the table row count suggests.

---

## Run the pipeline

```r
targets::tar_make()
```

The first run takes a few minutes; subsequent runs are incremental.

### Watch what's happening

```r
targets::tar_visnetwork()
targets::tar_progress()
targets::tar_outdated()
```

### Interrupting a run

`tar_make()` is safe to interrupt (`Ctrl-C`). Each target's value is
committed atomically.

### Re-running in-process

```r
targets::tar_make(callr_function = NULL)
```

Clearer error messages, no parallelism.

---

## Inspect the outputs

### Load the results bundle

```r
targets::tar_load(analysis_results)
str(analysis_results, max.level = 1)
```

| Element | What it is |
|---|---|
| `cfg`, `vc_opts`, `vb_opts` | Resolved configuration and the two threshold lists |
| `locations`, `grid_locations` | Study-area rows and grid cells |
| `location_centroids`, `site_grid`, `site_grid_summary` | Spatial pairing |
| `vectors`, `environment_cells`, `environment`, `resistance`, `bionomics`, `cases`, `burden` | Extraction outputs |
| `vector_seasonal`, `vector_climate`, `vector_burden`, `resistance_summary`, `bionomics_summary`, `seasonal` | Analysis outputs |
| `intervention_summary`, `intervention_burden`, `intervention_vector` | Intervention outputs, empty by default |
| `cases_available`, `cases_n` | Boolean and count for the case-context section |
| `qa` | Data-availability summary |
| `fig_*` | Character vector(s) of written figure paths |

### Open the reports

```r
browseURL("outputs/analysis/reports/qa_report.html")
browseURL("outputs/analysis/reports/analysis_report.html")
```

or from a shell, since `browseURL()` is not a shell command:

```bash
xdg-open outputs/analysis/reports/analysis_report.html
```

**Read the QA report first.** It tells you whether data are missing, filtered
out, or mis-joined before you interpret anything.

### A plain-text summary

`summarize_analysis.R` reads the cached bundle and writes
`analysis_summary.txt`. It is the fastest way to see the support counts and
any refusal:

```bash
Rscript summarize_analysis.R
sed -n '/Vector-climate/,/^$/p' analysis_summary.txt
```

Note that it reads the cache, not the database. If the cache is stale the
summary is stale, and the timestamp on the first line is how you tell.

---

## The output directory

After a successful run on the reference database:

```
outputs/analysis/
|-- figures/
|   |-- Case Study_vector_seasonal.png
|   |-- Case Study_vector_burden.png
|   |-- Case Study_resistance.png
|   `-- Case Study_bionomics.png
|-- data/
|   |-- qa.rds
|   `-- analysis_results.rds
`-- reports/
    |-- qa_report.html
    `-- analysis_report.html
```

**Four figures, not six.** The climate figures are absent because the
analysis refuses to estimate: `fig_vector_climate` returns
`character(0)` and the log says why. The seasonal figure is absent because
`fact_disease_case` is empty. `fig_intervention_*` are absent for the same
reason.

This is the expected state of a run on the reference database. A missing
figure is a refusal, not a failure, and the refusal reason is in the summary
and in the report.

### Where the cache lives

At **`data-analysis/_targets/`** — the project root, not under `outputs/`.
Use `targets::tar_destroy()` rather than `rm -rf`.

---

## Verify the run

A successful first run on the reference database should produce:

1. **Four PNG figures.** More if the underlying streams are populated:
   the climate figures appear once a cell reaches `min_n` paired months,
   and the seasonal figure once `fact_disease_case` has rows.
2. **Two RDS files** under `outputs/analysis/data/`.
3. **Two HTML reports** under `outputs/analysis/reports/`.
4. **No errored targets.**

```r
targets::tar_progress()
targets::tar_meta(fields = c("name", "error"), targets_only = TRUE)
```

Warnings are expected and are not failures: the empty intervention table, the
empty case table, and the deliberate climate refusal all surface as warnings.

```r
targets::tar_meta(fields = c("name", "warnings")) |>
  dplyr::filter(!is.na(warnings)) |>
  print(n = 40)
```

Anything naming `dropped`, `many-to-many` or a `ggplot` warning about groups
is worth reading; anything naming an empty table is the expected state.

---

## Next steps

| I want to... | Read |
|---|---|
| Change the study area, year range, or species filter | [Configuration](configuration.md) |
| Understand the pipeline structure | [Pipeline](pipeline.md) |
| Understand a specific figure | [Analysis modules](analysis-modules.md) |
| Query the database directly | [Data access](data-access.md) |
| Add a new analysis | [Pipeline → extending](pipeline.md#extending) |
| Debug an error | [Troubleshooting](troubleshooting.md) |
| Look up a term | [Glossary](glossary.md) |

---

## Cheat sheet

```r
# Run everything that's out of date
targets::tar_make()

# See what will run, and what ran
targets::tar_outdated()
targets::tar_progress()

# Load a result
targets::tar_load(analysis_results)

# Force a single target to re-run
targets::tar_invalidate(seasonal)
targets::tar_make()

# Force everything
targets::tar_destroy()
targets::tar_make()

# After re-running the ETL, invalidate scope, pairing and extraction
targets::tar_invalidate(c(
  locations, grid_locations, location_centroids,
  site_grid, site_grid_validated, site_grid_summary,
  vectors, environment_cells, environment, resistance, bionomics,
  cases, burden, interventions
))
targets::tar_make()
```

---

## A note on first-run performance

| Target | Typical cost |
|---|---|
| Scope and pairing | under a second each, except `site_grid` |
| `site_grid` | under a second for 639 sites × 849 cells |
| Extraction queries | seconds each |
| `environment_cells` | a few seconds for 40,180 rows |
| `vector_climate` | seconds; it refuses early when the support is short |
| `vector_burden` | under a second |
| Plot functions | a few seconds each |
| Quarto renders | tens of seconds each |

A typical "nothing changed" run finishes in a few seconds. The initial run
is dominated by the two Quarto renders.