# Architecture

## Data flow

```mermaid
flowchart LR
    ETL["Python ETL<br/>(data-integration)"]
    DB[("vbd_cdm.db<br/>SQLite or PostgreSQL")]
    R["R analysis<br/>(data-analysis)"]
    OUT["outputs/<br/>figures/<br/>reports/"]

    ETL -- writes --> DB
    DB -- reads --> R
    R --> OUT
```

The two projects share **only** the database. They have no shared code,
no shared configuration, and no shared test suite. This is deliberate: it
means the R side can be developed, versioned, and deployed independently
of the Python side, as long as both agree on the schema described in the
CDM contract.

The contract is one-directional in practice: the Python ETL writes it,
the R analysis reads it. The R side never writes to `vbd_cdm.db`.

## Project layout

```
data-analysis/
|-- _targets.R              pipeline definition (see pipeline.md)
|-- config.yml              study configuration (see configuration.md)
|-- summarize_analysis.R    plain-text summary of the last run
|-- DESCRIPTION             package metadata
|-- renv.lock               pinned dependencies
|-- R/
|   |-- config.R            new_analysis_config(), read_cfg(),
|   |                       read_db_block(), resolve_database()
|   |-- db.R                cdm_connect(), cdm_query(), cdm_backend()
|   |-- db_queries.R        all SQL - pure data access, no analysis
|   |-- qa.R                summarize_available_data()
|   |-- spatial_join.R      assign_site_grid(), summarise_site_grid()
|   |-- analysis_vector_seasonal.R    vector seasonality (primary)
|   |-- analysis_vector_climate.R     vector-climate associations (primary)
|   |-- analysis_vector_burden.R      vector-burden associations (primary)
|   |-- analysis_resistance.R         insecticide resistance (primary)
|   |-- analysis_bionomics.R          vector bionomics (primary)
|   |-- analysis_seasonal.R           case seasonality (contextual)
|   |-- analysis_glm.R                negative-binomial GLM (scaffold)
|   |-- analysis_dlnm.R               distributed-lag model (scaffold)
|   |-- analysis_inla.R               spatial BYM2 (scaffold)
|   `-- plot_helpers.R                theme_cdm(), palette, save_plot()
|-- inst/report/
|   |-- analysis_report.qmd           narrative report
|   `-- qa_report.qmd                 data-availability report
|-- outputs/analysis/       created by _targets.R at runtime
|   |-- figures/            PNG outputs from plot_*()
|   |-- data/               qa.rds, analysis_results.rds
|   `-- reports/            rendered HTML
`-- docs/                   this documentation
```

## Layering

The R side has **four layers**, each of which may only depend on the ones
below it:

```mermaid
flowchart TB
    L4["4. Reports<br/>inst/report/*.qmd"]
    L3["3. Plots<br/>plot_*(), plot_helpers.R"]
    L2["2. Analysis<br/>analyze_*(), assign_site_grid()"]
    L1["1. Data access<br/>db.R, db_queries.R"]

    L4 --> L3
    L3 --> L2
    L2 --> L1

    style L1 fill:#1E40AF,color:#fff
    style L2 fill:#3B82F6,color:#fff
    style L3 fill:#93C5FD,color:#000
    style L4 fill:#DBEAFE,color:#000
```

Each layer has a single responsibility:

- **Layer 1 - Data access.** Knows SQL, knows the schema, knows how to
  connect. Returns tibbles. Contains no statistics, no plotting, no file
  I/O beyond what the DB driver requires.
- **Layer 2 - Analysis.** Pure functions: tibbles in, lists out. Contains
  no SQL, no file I/O, no plotting. This is the layer that makes the
  `targets` cache correct - see *Purity* below.
- **Layer 3 - Plots.** Takes an analysis result plus a study name and an
  output directory, writes PNGs, returns the file paths. No analysis
  logic. No SQL. Uses `theme_cdm()` and `cdm_palette` for visual
  consistency.
- **Layer 4 - Reports.** Quarto documents that render the analysis
  results and embed the figures. No SQL, no analysis, no plotting.

Dependencies point strictly downward. A Layer 2 module that calls into
Layer 3 would break the cache; a Layer 3 module that queries the database
directly would break testability.

### `spatial_join.R` is a Layer 2 module

An earlier version of this document recorded `spatial_join.R` as a
violation of the layering rule, because it called `cdm_query()` and fetched
its own centroids. That refactor is complete and no exception remains:

| Function | Layer | Signature |
|---|---|---|
| `query_location_centroids(cfg, location_ids)` | 1 | returns `location_id`, `location_class`, `centroid_lat`, `centroid_lon` |
| `assign_site_grid(sites, grid_cells, max_distance_km)` | 2 | tibbles in, tibble out |
| `summarise_site_grid(site_grid)` | 2 | one-row tibble for the QA report |

`assign_site_grid()` takes its candidate cells as an argument, so a
sampling site can never be paired with a county centroid as long as the
caller filters on `location_class == "grid"`. `_targets.R` does, and
`site_grid_validated` aborts the pipeline when the pairing is empty,
because a silent zero-pairing would make the climate analysis fall back to
a spatial mean without saying so.

There is no documented purity exception anywhere in this project. If you
find yourself needing one, move the I/O into `db_queries.R` instead.

## The `cfg` object

Every layer above Layer 1 receives a `cfg` object - the result of
`new_analysis_config()` in `R/config.R`. It is a plain list with class
`"analysis_config"`. Its fields are the `vbd-cdm-analysis:` block from
`config.yml` plus two fields resolved from the `database:` block:

- `db_path` — a SQLite file path, or `NULL`.
- `db_url` — a full connection URL, or `NULL`.

Exactly one of `db_path` / `db_url` is non-`NULL` per run. That choice is
made by `resolve_database()` at the top of `_targets.R` and is encoded
into the `cfg` object.

`cfg` is passed by value; nothing mutates it. It is hashed by `targets`
as a single object, so **any change to any key in `config.yml`
invalidates every target that reads `cfg`** - which is nearly all of
them, including the extraction queries. See
[Configuration → Config invalidation](configuration.md#config-invalidation)
for the full picture.

The distinction between `cfg` and the rest of the pipeline: `cfg` is
*identity* (which study, which years, which database), not *data*. It
never grows.

### Thresholds live in targets, not in `cfg`

Four numeric policy settings are deliberately **outside** `cfg`, in their
own one-row lists:

| Object | Fields | Consumed by |
|---|---|---|
| `vc_opts` | `min_n`, `min_sites`, `max_grid_distance_km` | `assign_site_grid`, `site_grid_validated`, `vector_climate` |
| `vb_opts` | `min_cells` | `vector_burden` |

They are separate so that changing `min_n` invalidates the two analysis
targets and nothing else. Inside `cfg` the same change would invalidate
every extraction query, which is correct but expensive. The rule: *identity*
goes in `cfg`, *policy* goes in `vc_opts` / `vb_opts`.

## Purity

The cache is the whole reason for the layering rules. `targets` decides
whether to skip a target by hashing:

- the target's command (the R code),
- the value of every other target it reads,
- the value of any global object it references.

It **cannot** see:

- files that a target reads directly,
- database rows that a target queries directly,
- random numbers (unless the seed is a target input),
- time (`Sys.time()`),
- environment variables.

If a Layer 2 function reads a file, calls `cdm_query`, or calls
`Sys.time()`, `targets` will cache a result whose value depends on
something it didn't hash. On the next run, if that external thing has
changed, `targets` won't notice and will silently return a stale result.

This is why:

- **All SQL lives in `R/db_queries.R`.** The extraction targets are the
  only place the database is touched. If the database changes, you
  invalidate those targets manually (see *Database invalidation* below).

- **Dialect detection lives in `R/db.R::cdm_backend()`.** Every fact
  query calls it once with `cfg$db_path` and `cfg$db_url`, and passes
  the result to `.loc_clause()` so the JSON-array expansion uses the
  correct function (`json_each` on SQLite, `jsonb_array_elements_text`
  on PostgreSQL). This keeps the queries portable without duplicating
  dialect logic.

- **All analysis functions are pure.** No file reads, no DB, no time, no
  randomness. `assign_site_grid()` computes a haversine matrix and takes
  both sides as arguments.

- **Plot functions write files but produce no analysis.** Their outputs
  are file paths, which `targets` hashes like any other value.

- **RDS serialisation is a target, not an inline call.** `qa_rds` and
  `results_rds` write their payload to disk and return the path. The
  path is what `tar_quarto()` receives. Because they are file targets,
  `targets` hashes the file's contents and re-serialises when the
  sanitised object changes.

The `qa.R` module is pure and takes query outputs as arguments. It is
called from a target, not from a report, so its output is cached and
reusable.

## Why `targets`

Four properties matter here:

1. **Incrementality.** Editing `analysis_vector_climate.R` invalidates
   only the targets that call it, not the ones that don't. On a
   large-project rebuild, this is the difference between two minutes and
   two hours.

2. **Content hashing.** Every global that a target references is hashed
   as part of that target's dependency set. Because `cfg` is a single
   global, changing any key in `config.yml` invalidates every target
   that reads `cfg`. To get finer invalidation you would need to split
   `cfg` into per-consumer globals, which this project does not do for
   identity fields - only for the threshold objects described above.

3. **Parallelism.** Independent branches (`vectors`, `environment`,
   `resistance`, `bionomics`, `cases`, `burden`) can run concurrently if
   the DAG allows it. In practice the extraction targets run in
   parallel; everything downstream is sequential because it depends on
   the extraction results.

4. **Reproducibility.** `targets::tar_manifest()` shows exactly what ran.
   `targets::tar_meta()` shows when, how long, and with what warnings.

The cost of the four properties is the purity requirement above. A
`targets` pipeline is not a script; it's a DAG of pure functions. The
purity rules in this project exist to keep the DAG correct.

## The target graph

Forty-seven targets in the current definition. Grouped by function:

| Group | Targets |
|---|---|
| Scope | `locations`, `grid_locations` |
| Spatial pairing | `location_centroids`, `site_grid`, `site_grid_validated`, `site_grid_summary` |
| Extraction | `vectors`, `environment_cells`, `environment`, `resistance`, `bionomics`, `cases`, `burden`, `interventions` |
| Guards | `vectors_validated`, `environment_validated`, `cases_available`, `cases_validated` |
| QA | `qa` |
| Analysis | `vector_seasonal`, `vector_climate`, `vector_burden`, `resistance_summary`, `bionomics_summary`, `intervention_summary`, `intervention_burden`, `intervention_vector`, `seasonal` |
| Figures | `fig_vector_seasonal`, `fig_vector_climate`, `fig_vector_burden`, `fig_resistance`, `fig_bionomics`, `fig_intervention_*`, `fig_seasonal` |
| Bundle | `analysis_results`, `cfg_sanitized`, `qa_sanitized`, `results_sanitized` |
| Serialisation | `qa_rds`, `results_rds` |
| Reports | `qa_report`, `qa_report_published`, `analysis_report`, `analysis_report_published` |

Two of the extraction targets deserve a note on scope. `environment_cells`
asks for climate only on the cells that host a sampling site, which is 212
ids rather than 849 and 40,180 rows rather than several million.
`environment` asks for the spatial mean over every grid cell in scope and is
used for the QA table and a labelled descriptive, not for inference.
`burden` passes locations **and** grid locations, because
`fact_disease_burden` is stored on grid cells only and a locations-only
query returns zero rows.

## `tar_option_set()` defaults

`_targets.R` sets:

```r
tar_option_set(
  packages = c(
    "dplyr", "tidyr", "purrr", "tibble", "lubridate",
    "ggplot2", "patchwork", "scales",
    "glue", "cli", "fs", "here", "yaml",
    "DBI", "RSQLite", "RPostgres",
    "MASS", "broom",
    "gt", "jsonlite"
  ),
  format = "qs",
  memory = "transient"
)
```

- **`packages`** - attached inside every target's process. Add any
  package a target calls. If you forget one, the target errors with a
  `could not find function` error that only appears when the target
  actually runs.
- **`format = "qs"`** - the on-disk cache format. Fast, compressed,
  schema-stable. Do not change this without invalidating the cache;
  `targets` will error on an unreadable cache.
- **`memory = "transient"`** - targets are dropped from RAM after their
  last downstream consumer finishes. This keeps peak memory bounded on
  large pipelines, at the cost of re-loading targets when multiple
  downstream targets need them. For this project the trade-off is
  correct.

## Database invalidation

`targets` does not hash the database. If the CDM changes - a new batch
of vector observations is ingested, the environment grid is re-cut, the
resistance dataset is corrected - `targets` will happily reuse the
cached extraction results and produce stale figures.

**Manual (the current practice).** After re-running the ETL, invalidate
the extraction targets. The list must include the scope and pairing
targets, not only the fact queries, because a re-cut grid changes which
cells a site pairs to:

```r
targets::tar_invalidate(c(
  locations, grid_locations, location_centroids,
  site_grid, site_grid_validated, site_grid_summary,
  vectors, environment_cells, environment, resistance, bionomics,
  cases, burden, interventions
))
targets::tar_make()
```

**Automatic.** Add a hash target:

```r
tar_target(db_hash, tools::md5sum(cfg$db_path), format = "qs"),
tar_target(vectors, query_vectors(cfg, locations$location_id, db_hash = db_hash)),
```

...and add an unused `db_hash` argument to each `query_*` function so the
hash is a dependency. When the DB changes, `db_hash` changes, and
everything downstream invalidates automatically.

The automatic approach is cleaner but requires touching every query
function. It also only works for SQLite — `tools::md5sum()` cannot hash
a PostgreSQL database. For Postgres, an equivalent hash would need to be
computed server-side (e.g. `pg_stat_database` row counts, or a
user-maintained audit table).

If you adopt the automatic approach, do it uniformly - a half-migrated
pipeline is worse than either extreme.

## Outputs and the cache

Three directories under `outputs/analysis/` matter:

```
outputs/analysis/
|-- figures/     PNG files written by plot_*() functions
|-- data/        qa.rds, analysis_results.rds written by qa_rds/results_rds
`-- reports/     rendered HTML, copied by *_report_published
```

The `targets` cache lives at `_targets/` in the project root by default.
The `_targets.R` file does **not** override the cache location, so the
cache is at `data-analysis/_targets/`, not under `outputs/`.

If you want the cache under `outputs/analysis/`, add to `_targets.R`:

```r
tar_option_set(store = file.path(cfg$output_dir, "_targets"))
```

...but note this must happen *after* `cfg` is defined. The current
`_targets.R` calls `tar_option_set()` before building `cfg`, so moving
the store requires reordering the file.

`figures/`, `data/`, and `reports/` are **not** cached; they are file
targets. The plot functions run every time their inputs change, and
`tar_quarto` re-renders when its `.qmd` or its parameters change. This is
correct: file outputs should be regenerated when their inputs change, not
persisted in the cache.

## Adding a new module

Follow the existing layout:

1. New analysis function in `R/analysis_<name>.R`. Pure. Returns a list
   or tibble. If the analysis can refuse to estimate, return
   `insufficient` and a reason alongside the coefficients.
2. New plot function, either in the same file or in `plot_helpers.R` if
   it is genuinely shared. Writes PNGs, returns file paths. Guard it on
   whatever makes the figure meaningless, rather than drawing an empty
   panel.
3. New extraction function in `R/db_queries.R` if the analysis needs a
   table that no existing query returns.
4. New targets in `_targets.R` for extraction (if needed), analysis, and
   plotting. Put any numeric policy in its own `*_opts` list.
5. Add the analysis result and figure path to the `analysis_results`
   bundle so the report can access them.
6. Add a section to `inst/report/analysis_report.qmd`, and make the chunk
   emit the refusal reason when there is no figure.
7. Run `targets::tar_make()`. Only the new targets run.

See [Pipeline → extending](pipeline.md#extending) for the concrete
walkthrough.

## What this architecture deliberately does not do

- **No database writes from R.** The analysis side is read-only. All
  mutations - deduplication, FK repair, vocabulary standardisation -
  happen on the Python side, under explicit operator control.
- **No R-to-Python bridge.** No `reticulate`, no shared config file, no
  shared library. The database is the interface. This means a Python
  upgrade cannot break the R side, and vice versa.
- **No `config` package.** The two-block `config.yml` layout (analysis
  block + database block) conflicts with the `config` package's
  `default:` fallback convention, so the file is read directly via
  `yaml::read_yaml()`. There is no multi-environment switcher; use
  `DATABASE_URL` or a second checkout.
- **No test suite for the R side (yet).** `DESCRIPTION` declares
  `testthat` and `mockery` in `Suggests`, but the project has no
  `tests/` directory. The QA report serves as a smoke test: if the
  pipeline renders end-to-end, the extraction and analysis paths are
  working. This is a known gap; the pure Layer 2 functions are the
  obvious first targets.
- **No CI configuration.** The pipeline is run interactively. CI would
  need to (a) provision the CDM, (b) cache `renv/` and `_targets/`,
  (c) run `tar_make()` and assert on the rendered reports. None of this
  is currently scripted.