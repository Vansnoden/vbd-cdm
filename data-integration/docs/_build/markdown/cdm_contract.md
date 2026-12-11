# The VBD CDM contract

> **Status:** stable as of the schema revision that added `location_class`.
> Any change to the tables, columns, unique constraints, or value domains
> described here requires a coordinated migration *and* a matching update
> to `data-analysis/docs/data-access.md`, `data-analysis/docs/glossary.md`
> and `data-analysis/docs/analysis-modules.md`.

## 1. Purpose

The CDM is a **vector-centred** data warehouse for *Anopheles* and other
VBD-relevant arthropod surveillance. The single most important design rule:

> **Vectors are the study subject. Cases, environment, resistance, and
> bionomics are all interpreted in relation to them.**

This is why `fact_vector_observation` is the largest fact table, why the
ingestion pipeline runs even when `fact_disease_case` is empty, and why the
R analysis pipeline (`data-analysis/_targets.R`) treats case data as
*contextual* rather than *primary*.

## 2. Storage

| Environment   | URL                      | Notes                                                  |
|---------------|--------------------------|--------------------------------------------------------|
| Development   | `sqlite:///./vbd_cdm.db` | Default. Column types are permissive.                  |
| Production    | `postgresql://...`       | URL from `DATABASE_URL`. Uses `COPY` for bulk upserts. |

All timestamps are UTC. All dates are stored twice:

- as a `Date` column (`dim_time.date`) for SQL-level range filters, and
- as a **`YYYY-MM-DD` string FK** (`dim_time.date_id`) on every fact table,
  so joins never rely on dialect-specific date casting.

## 3. Grain

Every grain below is enforced by a named unique constraint, not by the
surrogate primary key. The `source_code` column is part of almost every fact
natural key: two products publishing the same measurement for the same
cell-day must coexist rather than overwrite one another.

| Table                          | Natural key                                                                                 |
|--------------------------------|---------------------------------------------------------------------------------------------|
| `fact_vector_observation`      | (location, day, species, source, life_stage, sex, collection_method)                        |
| `fact_environment`             | (location, day, variable, source)                                                           |
| `fact_insecticide_resistance`  | (location, day, species, insecticide, test_type, source, concentration, concentration_unit) |
| `fact_bionomics`               | (location, day, species, source)                                                            |
| `fact_disease_case`            | (location, onset_date, disease, method, source, case_status, age_group, sex)                |
| `fact_disease_burden`          | (location, year, disease, pathogen_species)                                                 |
| `fact_intervention`            | (location, start_date, disease, source, type)                                               |
| `fact_socioeconomic_condition` | (location, year, indicator, source)                                                         |
| `fact_health_facility`         | `facility_code` (unique)                                                                    |

Two columns in that list are easy to miss because they look
like measurements rather than identifiers:

- `fact_insecticide_resistance.concentration_unit` is in the key because
  `0.05` in percent and `0.05` in µg are different assays. A concentration
  without its unit is not a measurement.
- `fact_environment.source_code` is in the key because ERA5-Land and any
  second climate product would otherwise collide on
  `(location, day, variable)`.

## 4. Nullable natural-key columns

SQL treats `NULL` as **distinct** in unique indexes, so a nullable column
inside a unique constraint does not constrain anything. Five keys in this
schema contain a nullable column. The loader handles them two ways.

**Sentinel substitution** — the nullable column is filled with a fixed value
before insert:

| Table                         | Column                                   | Sentinel   |
|-------------------------------|------------------------------------------|------------|
| `fact_vector_observation`     | `life_stage`, `sex`, `collection_method` | `''`       |
| `fact_insecticide_resistance` | `concentration`                          | `-1.0`     |
| `fact_intervention`           | `intervention_type`                      | `''`       |
| `fact_disease_case`           | `case_status`, `age_group`, `sex`        | `''`       |

**In-batch collapse on a narrower key** — used where a sentinel would mean
inventing data:

| Table                 | Nullable key column   | Collapse key                      |
|-----------------------|-----------------------|-----------------------------------|
| `fact_disease_burden` | `pathogen_species`    | (location, year, disease)         |
| `dim_location`        | `location_code`       | (name, country_code, admin_level) |

`fact_environment` has no nullable column in its natural key, so neither rule
applies.

If you query these tables directly, treat `''` and `-1.0` as synonyms for
NULL. `data-analysis/R/db_queries.R` already does this.

## 5. Reserved identifiers and the two location vocabularies

### 5.1 Reserved values

| Identifier                                           | Meaning                                                                                                                                  |
|------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------|
| `dim_identification_method.method_code = 'ESTIMATE'` | Rows synthesised by `fix_cases.py` from burden estimates. The R analysis pipeline excludes these unless `include_estimated_cases: true`. |
| `location_code` starting with `GRID_`                | Environment grid cells. Not real administrative units.                                                                                   |
| `location_class = 'grid'`                            | Marker set on grid-cell rows by the environment ETL.                                                                                     |

Note there is **no** `dim_source.source_code = 'ESTIMATE'`. Provenance and
synthetic status are different axes: `source_code` says which product a row
came from, `method_code` says how it was produced. Earlier revisions of this
document conflated them.

### 5.2 `admin_level` and `location_class` answer different questions

This distinction caused a real defect and is the single most common source of
wrong counts against this schema.

| Column           | Question it answers               | Domain                                                                         |
|------------------|-----------------------------------|--------------------------------------------------------------------------------|
| `admin_level`    | *Which tier contains this row?*   | `admin0`, `admin1`, `admin2`, `admin3`, or `NULL` when no boundary contains it |
| `location_class` | *What kind of thing is this row?* | `boundary`, `grid`, `site`, `occurrence`                                       |

`admin_level` was never `'grid'` and must not be. A raster cell is *contained
by* an admin3 unit, so it carries `admin_level = 'admin3'` and
`location_class = 'grid'`.

The consequence: `WHERE admin_level = 'admin3'` returns wards **and** sampling
sites **and** raster cells. Counting administrative units requires
`WHERE location_class = 'boundary'`. Integrity check C20 exists to catch
this, because the wrong form produces a plausible-looking number with the
wrong denominator.

### 5.3 Country code and parent link are assigned by different phases

Two attributes place a location, and they do not imply one another.

| Attribute            | Assigned from                                                                         | Answers                                       |
|----------------------|---------------------------------------------------------------------------------------|-----------------------------------------------|
| `country_code`       | code, then name, then centroid (stage A6a)                                            | Which country the row is in                   |
| `parent_location_id` | a spatial pass that requires geometry to resolve inside a boundary polygon (stage A6) | Where the row sits in the administrative tree |

A location can therefore carry a valid country code and no parent. Such a row
is matched by a **country filter** and never by an **area filter**, because
study areas are resolved by walking the parent chain.

This is not hypothetical. In the evaluated build, 80.1% of
`fact_insecticide_resistance` rows reference locations with a null parent, so
four-fifths of the resistance record is invisible to any study-area query while
remaining fully present, countable and queryable by content. Both counts are
reported by the consolidation pass.

**Contract consequence.** Any query that scopes by area must join the parent
chain, and any query that scopes by country must not assume the result nests
inside an area. The two scopes can overlap partially in either direction; a
country’s classified-assay count can exceed the area-reachable total.

## 6. Value domains

### `fact_insecticide_resistance.mortality`

- Stored as a **percentage** in `[0, 100]`, not a proportion.
- Computed as `(n_insect_dead / n_insect_tested) * 100`.
- WHO thresholds: `>= 98` susceptible, `90-97.99` suspected, `< 90` resistant.

### `fact_vector_observation.infection_rate`

- Stored as a **proportion** in `[0, 1]`. *Not* the same convention as
  `mortality`. This asymmetry is deliberate (it matches how the field data
  were originally reported) but is a frequent source of bugs. Always check
  the column name before converting.

### `fact_intervention.coverage`

- Stored as a **percentage** in `[0, 100]`, matching `mortality` rather than
  `infection_rate`.

### `fact_environment.variable`

Free text. The R analysis pipeline only knows about variables registered in
`SUPPORTED_ENV_VARIABLES` (see `database/schemas.py`):

```default
2t, t2m, tp, d2m, rh, ndvi, evi, lst_day, lst_night,
temperature_mean, temperature_min, temperature_max,
rainfall_total, relative_humidity, aridity_index,
potential_breeding_sites
```

**Both `2t` and `t2m` are listed on purpose.** The ERA5 short name is
preserved verbatim when a raw ERA5 `.nc` is ingested, while a clipped file
produced with `--rename-t2m` writes `t2m`. They are the same physical
quantity and downstream code must treat them as such — either by requesting
one name and accepting that a source written with the other is invisible, or
by normalising on read.

Adding a new variable requires:

1. Registering it in `SUPPORTED_ENV_VARIABLES`.
2. Adding it to `config.yml` `env_variables` on the R side.
3. Optionally extending `data-analysis/R/db_queries.R::query_environment_cells`.

## 7. Upsert semantics — the loader is a *partial* update

This is a property of the ETL, not of the schema, but it is easy to get
wrong when you reason about the database, so it belongs here.

When a source upserts at a natural key that already exists, **only the
columns that source actually populates are updated.** Columns the source
does not touch are left at their existing values.

Concretely: the six MAP burden sources (`map_pf_*`, `map_pv_*`) share the
same natural key `(location_id, year, disease_code, pathogen_species)`.
Each writes exactly one value column — `cases_mean`, `incidence_rate`, or
`prevalence_rate`. Before the loader fix, the last source to run would wipe
the other two columns to NULL. After the fix, each source touches only its
own column, so all three coexist for the same `(location, year, disease, pathogen)`.

The rule the loader applies is: a column participates in the
`ON CONFLICT DO UPDATE SET` clause only if the incoming batch has at least
one non-null value for it. If a source is entirely null in a column for a
given batch, that column is left alone.

**Consequence for contract authors.** A new source that legitimately needs
to write NULL into an existing column (to clear it) cannot do so through
the normal upsert path. That is a known limitation; if it ever becomes
necessary, add a per-mapping flag (e.g. `null_authoritative`) and extend
`_upsert_sqlite` / `_upsert_postgresql` / `_copy_upsert_postgresql` to
include such columns unconditionally.

## 8. Provenance granularity

`dim_source` is keyed on `source_code`, which identifies a **product**, not
a file. A product delivered as several files shares one dimension row and one
`version` value.

| Question                                   | Answerable from the database   |
|--------------------------------------------|--------------------------------|
| Which product did this fact row come from? | Yes, always                    |
| Which file within that product?            | **No**                         |

This matters when a product’s files are heterogeneous. In the evaluated
build, the eight IRMapper resistance files all resolve to a single
`dim_source` row, so a question of the form “which susceptibility file
contributes the study-area records” cannot be asked of the database. Any
per-file breakdown requires the mapping files, not SQL.

Adding a file-level identifier to `dim_source` (or a `file_code` column on
the fact tables) would close this; it is listed as future work rather than
as a defect, because product-level attribution is complete and reliable for
every row.

## 9. What the contract does *not* guarantee

- **Location coverage.** A `location_id` present in `dim_location` is not
  guaranteed to have rows in every fact table.
- **Parentage.** A location may carry a valid `country_code` and a null
  `parent_location_id`. See §5.3. Any area-scoped query must be written
  knowing that unplaceable rows exist and are excluded by construction.
- **Populated `fact_disease_case`.** Many deployments have zero observed
  case rows. The burden-expansion path can synthesise them, and the
  configuration may decline to. See `data-analysis/docs/troubleshooting.md`.
- **Non-null `concept_id`.** Vocabulary standardisation is optional; the FK
  is nullable.
- **Populated `fact_disease_burden` value columns.** When a MAP raster is
  entirely nodata over the study area, the ingest still produces grid-cell
  rows with all three value columns NULL. Filter on `> 0` before using.
- **A uniform resistance yield.** The share of assays that carry a
  classification varies by product and by scope by more than an order of
  magnitude. Report the denominator with any resistance figure.

## 10. Change procedure

1. Edit `database/models.py`.
2. `alembic revision --autogenerate -m "..."`.
3. **Inspect the generated migration.** Alembic does not detect:
   - changes to `NATURAL_KEY_CONFIG` in `etl/loaders/db_loader.py`,
   - changes to unique constraints that are only enforced via `UniqueConstraint`,
   - partial indexes with a `WHERE` clause,
   - renames vs. drop+create.
4. Run `python -m scripts.verify_country_codes --verbose` and
   `python scripts/explore_data.py` to confirm nothing regressed.
5. Rebuild twice from empty and compare digests. A schema change that alters
   row order will move the digest even when nothing is wrong, so treat a
   digest change as expected here and record the new value.
6. Update this file and the three R-side documents named in the header.
