# Glossary

Terms appear in the context of *this project*. Where a term has a
broader meaning in epidemiology or statistics, the definition here is
the one that applies to the code in `data-analysis/` and
`data-integration/`.

---

## Acronyms

| Term | Meaning |
|---|---|
| **CDM** | Common Data Model. The SQLite/PostgreSQL schema produced by the Python ETL. |
| **ETL** | Extract, Transform, Load. The Python ingestion pipeline. |
| **VBD** | Vector-Borne Disease. |
| **WHO** | World Health Organization. Source of the insecticide-resistance mortality thresholds. |
| **IR** | Insecticide Resistance. Used in table names like `fact_insecticide_resistance`. |
| **IRS** | Indoor Residual Spraying. An intervention type; not in the analysis pipeline. |
| **ITN / LLIN** | Insecticide-Treated Net / Long-Lasting Insecticidal Net. An intervention type; not in the analysis pipeline. |
| **EIR** | Entomological Inoculation Rate. **Not computed by this pipeline.** |
| **VGSC** | Voltage-Gated Sodium Channel. The gene carrying knockdown-resistance mutations. |
| **FDR** | False Discovery Rate. Applied via Benjamini-Hochberg. |
| **DLNM** | Distributed-Lag Non-linear Model. Scaffolded in `analysis_dlnm.R`. |
| **BYM2** | Besag-York-Mollie spatial random effect, reparameterised. Scaffolded in `analysis_inla.R`. |
| **GADM** | Global Administrative Areas. Source of the location vocabulary. |
| **IDOMAL** | The malaria ontology, built on BFO. Source of the disease vocabulary. |
| **NCBI** | National Center for Biotechnology Information. Source of the vector taxonomy. |
| **IRAC** | Insecticide Resistance Action Committee. Chemical-class groupings. |
| **OBO** | Open Biomedical Ontologies format. The serialisation IDOMAL ships in. |

---

## The CDM schema

### Schema concepts

| Term | Meaning |
|---|---|
| **Dimension** | A `dim_*` table. Descriptive attributes shared across facts. |
| **Fact** | A `fact_*` table. One row per observation or event, carrying FKs to dimensions. |
| **Star schema** | Facts at the centre, dimensions around the edge. No snowflaking except via `dim_concept`. |
| **Grain** | What one row of a fact table represents. Enforced by a natural-key unique constraint, not by the primary key. |
| **Natural key** | The columns that uniquely identify a row without the surrogate key. Configured per table in `NATURAL_KEY_CONFIG`. |
| **Surrogate key** | An autoincrement integer primary key. |
| **Sentinel** | A placeholder written into a nullable natural-key column before insert. `''` for text, `-1.0` for `concentration`. |
| **In-batch collapse** | The alternative to a sentinel: where inventing a value would be wrong, duplicates within a batch are collapsed on a narrower key. Used for `fact_disease_burden.pathogen_species` and `dim_location.location_code`. |
| **Upsert** | Insert-or-update keyed on the natural key. |
| **Partial update** | The loader updates only the columns a source actually populates, which is what lets several products share a natural key. |

### The two location attributes

| Term | Meaning |
|---|---|
| **`admin_level`** | Which **tier** contains a row: `admin0`, `admin1`, `admin2`, `admin3`, or `NULL` when no boundary contains it. |
| **`location_class`** | What **kind of thing** a row is: `boundary`, `grid`, `site`, `occurrence`. |
| **Tier vs class** | A raster cell is contained by an admin3 unit, so it has `admin_level = 'admin3'` **and** `location_class = 'grid'`. Filtering on `admin_level` alone mixes all three kinds. |
| **Placeable** | A location with a non-null `parent_location_id`, so a study-area query can reach it. |
| **Unplaceable** | A location with a null parent. It may still have a valid `country_code`, so a country filter matches it while an area filter never does. |

### Dimensions

| Table | What it describes |
|---|---|
| `dim_time` | One row per calendar day, 1900-01-01 ... 2026-12-31. |
| `dim_location` | Administrative units **and** environment grid cells, distinguished by `location_class`. |
| `dim_source` | Provenance. One row per **product**, not per file. |
| `dim_vector` | Species and subspecies. |
| `dim_disease` | Disease codes, ICD-10 aligned where possible. |
| `dim_insecticide` | Insecticide codes, IRAC-group aligned where possible. |
| `dim_identification_method` | Diagnostic method codes. `'ESTIMATE'` is reserved. |
| `dim_resistance_test_type` | Bioassay type. |
| `dim_socioeconomic_indicator` | World Bank indicator codes. |
| `dim_vocabulary`, `dim_concept` | External vocabulary registry and its concepts. |

### Facts

| Table | One row per... |
|---|---|
| `fact_vector_observation` | species x day x site x source x stage x sex x method |
| `fact_environment` | variable x day x site x source |
| `fact_insecticide_resistance` | species x insecticide x concentration x unit x test type x day x site x source |
| `fact_bionomics` | species x day x site x source |
| `fact_disease_case` | reported case group |
| `fact_disease_burden` | yearly burden estimate (location x year x disease x pathogen) |
| `fact_intervention` | intervention event |
| `fact_socioeconomic_condition` | yearly indicator |
| `fact_health_facility` | facility |
| `fact_concept_map` | the vocabulary decision currently in force for a raw value |
| `fact_resolution_log` | one witnessed decision per value per run |

### Reserved values

| Value | Meaning |
|---|---|
| `identification_method_code = 'ESTIMATE'` | Row synthesised by the burden expansion. Not an observation. |
| `location_class = 'grid'` | Location is an environment pixel, not an administrative unit. |
| `location_code` starting with `GRID_` | Same as above. |
| `mortality` in `[0, 100]` | Percentage, not proportion. WHO thresholds are `98` and `90`. |
| `infection_rate` in `[0, 1]` | Proportion, not percentage. Deliberately different from `mortality`. |
| `coverage` in `[0, 100]` | Percentage. |
| Sentinel `''` | Stands in for `NULL` in text natural-key columns. |
| Sentinel `-1.0` | Stands in for `NULL` in `fact_insecticide_resistance.concentration`. |

---

## Data access (R side)

| Term | Meaning |
|---|---|
| `cdm_connect(db_path, db_url)` | Opens a `DBIConnection`. Priority: `db_url` → `db_path` → `DATABASE_URL` → `SQL_LITE_DB_NAME`. |
| `cdm_query(sql, params, con, db_path, db_url)` | Runs a SQL string, returns a tibble. `list()` is treated as `NULL`. |
| `cdm_backend(db_path, db_url)` | Detects the SQL dialect. Used by `.loc_clause()`. |
| `resolve_location_ids(...)` | Turns country codes, a tier and/or name substrings into a tibble of locations, optionally expanded downward through the parent chain. |
| `resolve_grid_location_ids(...)` | The grid cells over the same area, filtered on `location_class = 'grid'`. |
| `query_location_centroids(cfg, ids)` | Centroids for both classes in one query. |
| `query_*()` | One function per fact table in `R/db_queries.R`. |
| **`cell_coverage` attribute** | Attached to the wide environment frame by `query_environment()`, recording how many cells contributed and how many were requested. Read it before describing the series as a study-area mean. |
| **Two scope attributes** | `country_code` (assigned from code/name/centroid) and `parent_location_id` (assigned from geometry). They are independent and the resulting scopes are **not nested**. |

---

## Analysis (R side)

| Term | Meaning |
|---|---|
| **Per-site mode** | `analyze_vector_climate()` with `environment_cells` and `site_grid`. The estimand is a correlation within a grid cell; cells are the replicates. |
| **Pooled mode** | `analyze_vector_climate()` with `environment`. A spatial-mean series, labelled `support = "pooled_spatial_mean"`. |
| **Aggregation** | The period to which vectors and climate are aggregated before joining: `"monthly"`, `"weekly"`, `"daily"`. |
| **Vector abundance** | The response column. Auto-detected: `count`, then `density_per_trap`, then the first column. |
| **Bartlett effective n** | `n_effective`, the sample size adjusted for serial correlation in both series. Monthly abundance and monthly rainfall are both autocorrelated, so the naive `n` overstates the information. All p-values use it. |
| **`p_naive`** | The uncorrected p-value, retained for comparison. Reporting it as the result is the error the effective-n correction exists to prevent. |
| **Lag correlation** | r between the climate variable at *t - k* and abundance at *t*. |
| **Optimal lag** | The lag maximising `r`. Selected by `slice_max(r)`, **not** by significance. |
| **Climate envelope** | Mean +/- SD abundance within each decile of a climate variable. |
| **Seasonal pattern** | Monthly means of both series, each normalised to `[0, 1]`. |
| **Benjamini-Hochberg (BH)** | FDR-controlling adjustment. Adds `p_adj` and `n_tests`. |
| **Estimable** | The verdict a module returns before any coefficient. `insufficient = FALSE` means the support cleared both thresholds. |
| **`insufficient`** | Logical. `TRUE` means no coefficient is reported. |
| **`insufficient_reason`** | A sentence naming the binding constraint, generated from the measured counts. |
| **Temporal bound** | Distinct sampling periods < `min_n`. Not relieved by more climate data. |
| **Coverage bound** | Cells carrying both streams < cells carrying vectors. Relieved by a wider climate footprint. |
| **Within-year rank correlation** | The primary estimator in `analyze_vector_burden()`. Each cell contributes once per year, so the estimate carries no repeated-measures inflation. |
| **Pooled rho** | The cell-year correlation across all years. Descriptive only; a well-sampled cell enters it several times. |
| **WHO thresholds** | `>= 98%` susceptible, `90-97.99%` suspected, `< 90%` resistant. Applied on the Python side. |
| **Bionomics** | Vector behaviour traits: feeding preference, biting location, resting behaviour, larval site type. |
| **Anthropophagic / Zoophagic / Mixed** | Feeding preference: humans / animals / no strong preference. |
| **Endophagic / Exophagic / Mixed** | Biting location: indoors / outdoors / both. |
| **Endophilic / Exophilic / Mixed** | Resting behaviour: indoors / outdoors / both. |
| **Sporogonic cycle** | Parasite development inside the mosquito. Temperature-dependent, 10-14 days at tropical temperatures. Motivates the lag analysis. |
| **Purity** | The property that an analysis function depends only on its arguments. Required for cache correctness. |

---

## Pipeline (`targets`)

| Term | Meaning |
|---|---|
| **Target** | A node in the DAG. Has a name, a command, and a cached value. |
| **DAG** | Directed Acyclic Graph. |
| **Cache / store** | The `_targets/` directory. Safe to delete; expensive to rebuild. |
| **`tar_make()`** | Run the pipeline, executing only out-of-date targets. |
| **`tar_target()`** | Declare a target. |
| **`tar_quarto()`** | Render a `.qmd` as a target. |
| **`tar_load()`, `tar_read()`** | Load a target's value; read it without binding. |
| **`tar_invalidate()`** | Force a target to re-run without deleting the cache. |
| **`tar_destroy()`** | Delete the cache. |
| **`tar_manifest()`** | Print every target and its command. |
| **`tar_visnetwork()`** | Interactive DAG. |
| **`tar_progress()`, `tar_meta()`** | What ran; when, how long, with what warnings. |
| **`tar_outdated()`** | List targets that would run next. |
| **`tar_option_set()`** | Pipeline-wide defaults. |
| **`tar_source()`** | Source every file in `R/`. |
| **`cfg`** | The single **identity** object passed to nearly every target. |
| **`vc_opts`, `vb_opts`** | The **policy** objects: climate and burden thresholds. Kept separate from `cfg` so a threshold change invalidates the analysis targets only. |
| **`sanitize_for_quarto()`** | Replaces `NA` with `NaN`/`""` so parameters survive Quarto's YAML round-trip. |
| **`analysis_results`** | The bundled list of every analysis output and figure path. |
| **`qa_rds`, `results_rds`** | File targets that serialise the sanitised bundles. |
| **`*_report_published`** | File targets that copy the rendered HTML into `outputs/analysis/reports/`. |
| **`site_grid`, `site_grid_validated`, `site_grid_summary`** | The spatial pairing, the guard that aborts on an empty pairing, and its one-row summary. |
| **`*_validated`** | A guard target that aborts the pipeline if its input is empty. |
| **`summarize_analysis.R`** | Not a target. A script that reads the cached bundle and writes `analysis_summary.txt`. |

---

## Configuration (R side)

| Term | Meaning |
|---|---|
| `config.yml` | The single source of truth. Two top-level blocks. |
| `read_cfg(key)` | Reads a required key. Aborts if missing. |
| `read_cfg_opt(key, default)` | Reads an optional key. |
| `read_db_block()` | Returns the whole `database:` block. |
| `resolve_database(db_block)` | Turns the block into `list(db_path, db_url)`. |
| `normalize_all_list(x)` | Collapses `[]`, `["ALL"]`, `["*"]` to `NULL`. Errors if `"ALL"` is mixed with explicit values. |
| `study_area` | `admin_level` (a **tier**) plus `names`. Expanded downward through the parent chain. |
| `locations` | A bare name list with no tier filter. Retained for compatibility; prefer `study_area`. |
| **Config invalidation** | Because `cfg` is a single global, changing any identity key invalidates every target that reads it. Policy keys are exempt. |

---

## ETL (Python side)

| Term | Meaning |
|---|---|
| **Extractor** | Reads a source file into a pandas DataFrame. |
| **Transformer** | Turns a source DataFrame into per-table DataFrames using a mapping CSV. |
| **Loader** | Upserts DataFrames into the CDM. |
| **Consolidator** | Post-load cleanup: FK repair, classification, deduplication, vocabulary matching, and the parentage census. |
| **Mapping CSV** | Declares how source columns become CDM columns. Nine columns. |
| **Transform** | A named operation on a value: `none`, `map`, `resolve`, `cast`, `date_parse`, `format_date`, `split`, `unit_convert`, `coalesce`, `concat`, `derive_category`. |
| **`ref`** | A transform parameter that triggers a dimension FK lookup. |
| **Orphan** | A fact row whose FK does not exist in the referenced dimension. |
| **Quarantine** | Orphans whose FK is NOT NULL and cannot be repaired are copied to `_quarantine_<table>` before deletion. |
| **Aggregation-aware reassignment** | When two fact rows collide after an FK reassignment, SUM counts, AVG rates, MIN categoricals. |
| **`location_class` assignment** | `normalize_location_classes`, stage A6b. Classifies a row into boundary/grid/site/occurrence from its own geometry and provenance. |
| **`admin_level` derivation** | `normalize_admin_levels`, stage A6b. Derives the containing tier from the parent chain, so an unparented row keeps `NULL`. |
| **Parentage census** | The validation phase's report of placeable and unplaceable fact rows per table. |
| **DBSCAN** | Density-based clustering used by one merge path. Operates on haversine distance with `eps = 5 km` by default. |
| **ISO alpha-2 / alpha-3** | Two- and three-letter country codes. The CDM stores alpha-2. |
| **Staging table** | A temporary table used by the PostgreSQL COPY path. |
| **Alembic** | The schema-migration tool. |
| **`alembic_version`** | Alembic's bookkeeping table. Excluded from every schema-inspection routine. |

---

## Vocabularies

| Term | Meaning |
|---|---|
| **Pack** | A directory under `vocabularies/registry/` holding a `manifest.yaml`. Two kinds: concept and parameter. |
| **Concept pack** | Declares concepts and a `field_scope` it may govern. |
| **Parameter pack** | Declares policy values and nothing to match against. `who-resistance` is one. |
| **Vocabulary** | A named external taxonomy. |
| **Concept** | One term in a vocabulary. |
| **`concept_id`** | The FK from a dimension row to `dim_concept`. |
| **`standard_code`** | The vocabulary's own code for the matched concept (e.g. `GID_2_KEN.3_1`). |
| **The ladder** | Six rungs: exact, normalised, alias, fuzzy, ambiguous, unresolved. |
| **`auto_accepted`** | A concept was applied. The only decision that authorises stamping or rewriting. |
| **`needs_review`** | A match whose band was not good enough to apply unsupervised. |
| **`rejected`** | A human verdict. Never produced by the resolver. |
| **`unresolved`** | No match at any rung. |
| **fuzzy threshold / margin** | Read from the pack on every call. No default anywhere in the resolver. |
| **`registry_digest`** | SHA-256 over sorted `(pack_id, version)` pairs of both kinds. The provenance stamp recorded with every decision. |
| **`dim_vocabulary.extra`** | `{"checksum_artefact": "manifest"|"csv"}`. Two writers hash two different artefacts into one column. |
| **Ledger vs bridge** | `fact_resolution_log` is append-only, one row per value per run. `fact_concept_map` is the current state, one row per value. |
| **`is_approved`** | Three-state human verdict: `NULL` unreviewed, `TRUE` approved, `FALSE` rejected. No automated writer touches it. |
| **Alias rung defect** | IDOMAL synonyms are stored as raw `Synonym('...', scope='EXACT')` strings, so the alias rung never fires for that pack. See [Vocabulary → Known limitation](vocabulary.md). |