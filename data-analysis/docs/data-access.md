# Data access

The data-access layer is two files:

- `R/db.R` — connection handling and the generic query runner.
- `R/db_queries.R` — every SQL statement in the project.

Nothing else in the R side should contain SQL. If you need a new query,
add it to `db_queries.R` and call it from a `targets` extraction target.

---

## Connecting

`cdm_connect()` resolves a database in this priority order:

1. The `db_url` argument, if non-`NULL` and non-empty.
2. The `db_path` argument, if non-`NULL` and non-empty.
3. The `DATABASE_URL` environment variable.
4. The `SQL_LITE_DB_NAME` environment variable (default `"vbd_cdm.db"`).

```r
source("R/db.R")

con <- cdm_connect("../data-integration/vbd_cdm.db")
con <- cdm_connect(db_url = "postgresql://user:pw@host:5432/vbd_cdm")
con <- cdm_connect()

DBI::dbDisconnect(con)
```

### Dialect detection

`cdm_backend(db_path, db_url)` returns `"sqlite"` or `"postgresql"`,
mirroring `cdm_connect()`'s resolution order. It is used internally by
`db_queries.R` to pick the correct JSON-array SQL function for the
location filter.

### Path resolution

A relative `db_path` is resolved with `here::here()`, which anchors to
the project root (the directory containing `DESCRIPTION`). An absolute
`db_path` is used as-is.

### Supported URL schemes

- `sqlite:///absolute/path/to/vbd_cdm.db` — SQLite (three slashes)
- `postgresql://user:password@host:port/dbname` — PostgreSQL

Any other scheme aborts with `Unsupported DATABASE_URL scheme`.

---

## Running a query

`cdm_query(sql, params = NULL, con = NULL, db_path = NULL, db_url = NULL)`

- Returns a `tibble`.
- `params` may be `NULL`, a `list()`, or a named list. An empty list is
  treated as `NULL`.
- If `con` is `NULL`, a new connection is opened and closed for that one
  call.

```r
df <- cdm_query("SELECT COUNT(*) AS n FROM fact_vector_observation")

df <- cdm_query(
  "SELECT * FROM dim_location WHERE country_code = ?",
  list("KE")
)

con <- cdm_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)
a <- cdm_query("SELECT ...", con = con)
b <- cdm_query("SELECT ...", con = con)
```

`cdm_query()` is `SELECT`-only in intent but not enforced.

There is an internal helper `cdm_query_cfg(cfg, sql, params)` that
short-circuits the dialect resolution by using `cfg$db_path` and
`cfg$db_url`. Every query in `db_queries.R` calls it.

---

## Two ways to scope a query

The CDM offers two independent scope attributes, and they are not
interchangeable. This is the single most important thing to understand before
writing a query.

| Attribute | Set by | Matches rows that |
|---|---|---|
| `country_code` | consolidation stage A6a, from code, then name, then centroid | are **in that country** |
| `parent_location_id` | consolidation stage A6, from geometry resolving inside a boundary polygon | are **in that administrative tree** |

A row can have a country and no parent. In the evaluated build about
four-fifths of `fact_insecticide_resistance` rows reference such locations.

Consequences:

- A **study area** is a walk of `parent_location_id`. It cannot reach an
  unplaceable row, however relevant that row is.
- A **country filter** matches unplaceable rows too, because the country
  attribute does not depend on the parent chain.
- The two scopes are therefore **not nested**. A country's count of
  classified resistance assays can exceed the number of assays reachable
  through any parent chain in the whole database, because each is counting a
  different subset.

Whenever you report a subset, report the denominator it was drawn from.
"63 of 186 study-area assays" and "63 of 20,926 stored assays" are both true
and mean very different things; neither is interpretable without the
intermediate step of how many assays are placeable at all.

---

## Location resolution

### `resolve_location_ids`

```r
resolve_location_ids(
  countries   = NULL,
  locations   = NULL,
  admin_level = NULL,
  db_path     = NULL,
  db_url      = NULL,
  descendants = TRUE
)
```

Returns `location_id`, `name`, `country_code`, `admin_level`,
`location_class`, plus the matched tier.

**Arguments:**

- `countries` — ISO alpha-2 codes, uppercased then matched exactly.
  `"ALL"`, `[]`, and `NULL` all skip the country filter.
- `locations` — names matched exactly or as a substring. `"ALL"` disables
  the filter.
- `admin_level` — the **tier** the named units sit at (`admin1`, `admin2`,
  ...). A location class is rejected, because a class is not a tier.
- `descendants` — when `TRUE`, the matched units are expanded downward
  through `parent_location_id`, which is what makes a study area yield its
  wards, sites and grid cells.

**Abort / warning behaviour:**

- Zero rows match → abort, printing the resolved filter values.
- More than 20 rows match a bare `locations` list → warning.

### `resolve_grid_location_ids`

```r
resolve_grid_location_ids(countries, locations, admin_level, db_path, db_url)
```

The grid cells over the same area, from the same parent-chain walk. Filters
on `location_class = 'grid'`, which is the only correct way to identify a
raster cell: `admin_level` is the *containing tier*, so every cell also has
an `admin1`..`admin3` value and a tier filter would return it alongside the
wards.

### `query_location_centroids`

```r
query_location_centroids(cfg, location_ids)
```

Returns `location_id`, `location_class`, `centroid_lat`, `centroid_lon` for
both class sets in one query, so the spatial join cannot disagree with the
resolvers about which rows are which. `location_class` is returned so the
caller can filter to `grid` for candidate cells and to `site`/`occurrence`
for the observations.

---

## The query catalogue

Every function takes a `cfg` object and an integer vector of `location_id`s.
Passing `NULL` or an empty vector means "all locations".

| Function | Returns | Notes |
|---|---|---|
| `resolve_location_ids(...)` | `location_id`, `name`, `country_code`, `admin_level`, `location_class` | Aborts on zero matches. |
| `resolve_grid_location_ids(...)` | same, filtered to `location_class = 'grid'` | |
| `query_location_centroids(cfg, location_ids)` | `location_id`, `location_class`, `centroid_lat`, `centroid_lon` | Both classes in one query. |
| `query_cases(cfg, location_ids)` | `date`, `year`, `month`, `week`, `season`, `case_count` | Daily aggregated counts. Excludes `'ESTIMATE'` rows unless `cfg$include_estimated_cases`. Empty in the default configuration. |
| `query_vectors(cfg, location_ids, species_filter)` | `location_id`, `date`, `year`, `month`, `species_name`, `vector_code`, `count`, `density_per_trap`, `infection_rate` | **Carries `location_id`**, which is what makes the per-site join possible. Species filter is exact, case-insensitive. |
| `query_environment_cells(cfg, location_ids)` | `location_id`, `date`, `year`, `month`, `variable`, `value` | **Long format, one row per variable per cell-day.** This is the query the per-site climate analysis uses. |
| `query_environment(cfg, location_ids)` | `date`, `year`, `month`, plus one column per variable | **Wide format, spatial mean.** No `location_id`; how many cells contributed travels in the `cell_coverage` attribute. |
| `query_resistance(cfg, location_ids)` | Full width including all VGSC counts and `source_code` | `mortality` is a percentage in `[0, 100]`. |
| `query_bionomics(cfg, location_ids)` | `bionomics_id`, `location_id`, `date`, `year`, `month`, `species_name`, `vector_code`, `biting_rate`, `feeding_preference`, `biting_location`, `resting_behavior`, `larval_site_type` | Full width. |
| `query_burden(cfg, location_ids)` | `location_id`, `location_class`, `location_name`, `year`, `incidence_rate`, `prevalence_rate`, `mortality_rate`, `cases_mean`, `disease_name`, `disease_code` | **Carries `location_id`**, on grid cells. Yearly; no `dim_time` join. |
| `query_interventions(cfg, location_ids)` | `intervention_id`, `intervention_type`, `coverage`, `date`, `year`, `month`, `disease_name`, `disease_code` | Empty in the default configuration. |
| `query_socioeconomic(cfg, location_ids)` | `year`, `indicator_value`, `indicator_name`, `indicator_code`, `unit`, `location_name` | Not wired into the pipeline. |

### Which are actually used by the pipeline

`_targets.R` calls `resolve_location_ids`, `resolve_grid_location_ids`,
`query_location_centroids`, `query_vectors`, `query_environment_cells`,
`query_environment`, `query_resistance`, `query_bionomics`, `query_cases`,
`query_burden` and `query_interventions`.

`query_socioeconomic` exists but is not called.

### Two environment queries, not one

`query_environment_cells()` and `query_environment()` are not alternatives;
they answer different questions and the pipeline uses both.

| | `query_environment_cells` | `query_environment` |
|---|---|---|
| Shape | long, one row per variable per cell-day | wide, one row per day |
| Carries `location_id` | yes | no |
| Spatial unit | the individual grid cell | a mean over contributing cells |
| Used for | the per-site climate analysis | the QA table and a labelled descriptive |

`query_environment()` attaches a `cell_coverage` attribute recording how many
cells contributed and how many were requested. The wide frame's row count
cannot reveal this, because the `AVG` collapses that dimension: a mean over
five pixels and a mean over 849 are different quantities and both produce
4,018 rows. Read the attribute before describing the series.

---

## The location filter

`.loc_clause()` builds the `IN (...)` fragment used by every fact query.
It imposes **no upper bound** on the number of IDs. The full set is
JSON-encoded into a single parameter and expanded server-side:

- SQLite: `SELECT value FROM json_each(?)`
- PostgreSQL: `SELECT value::int FROM jsonb_array_elements_text(?::jsonb)`

The dialect is selected by `cdm_backend()`, passed through `query_*()` via
the `backend` argument.

**Practical consequence:** a study area with any number of grid cells will
produce a correctly scoped query. There is no silent fan-out to the whole
`dim_location` table. If a query returns far more rows than expected, the
cause is elsewhere: an empty `countries`/`locations` in `config.yml`, or a
species/disease filter that matched everything.

---

## What the queries don't do

### No per-cell aggregation inside `query_environment`

`query_environment()` returns the spatial mean. It does not offer per-cell
series; that is `query_environment_cells()`. If you need one series per
cell, use the latter and do the aggregation in the analysis layer, which is
what `analyze_vector_climate()` does.

### No species-filter pushdown to environment

`fact_environment` is species-agnostic. `query_environment_cells()` accepts
`cfg` but reads only `cfg$env_variables`, the year range and the connection
settings.

### No time-series decomposition or lagging

Every query returns rows as stored. If you need a monthly series, lagged
values, or seasonal aggregation, do it in the analysis layer.

### No fallback for missing variables

If `cfg$env_variables` contains a name that does not exist in
`fact_environment`, the query returns zero rows for it — the `pivot_wider`
then produces a column of all `NA`. The `environment_validated` target
aborts when the **entire** environment result is empty, but a partial miss
is not caught. Verify with:

```sql
SELECT variable, COUNT(*) FROM fact_environment GROUP BY variable;
```

### No placeable-row count

No query reports how many of the rows it returned sit on a location with a
null parent. If you are reporting a study-area subset of a table that
contains unplaceable rows, count them separately:

```sql
SELECT COUNT(*) AS assays,
       SUM(l.parent_location_id IS NULL) AS unplaceable
FROM fact_insecticide_resistance r
JOIN dim_location l ON r.location_id = l.location_id;
```

### No date normalisation beyond `as.Date()`

Every query converts `date` from the CDM's `YYYY-MM-DD` string to an R
`Date`. Time zones are not considered; all dates are treated as UTC.

---

## Querying the DB directly

```r
con <- cdm_connect()

DBI::dbGetQuery(con, "
  SELECT v.species_name, COUNT(*) AS n
  FROM fact_vector_observation o
  LEFT JOIN dim_vector v ON o.vector_code = v.vector_code
  GROUP BY v.species_name
  ORDER BY n DESC
")

DBI::dbGetQuery(con, "
  SELECT variable, COUNT(*) AS n
  FROM fact_environment
  GROUP BY variable
  ORDER BY variable
")

DBI::dbGetQuery(con, "
  SELECT location_class, admin_level, COUNT(*) AS n
  FROM dim_location
  GROUP BY location_class, admin_level
  ORDER BY location_class, admin_level
")

DBI::dbDisconnect(con)
```

That third query is a useful habit. It is the fastest way to see whether a
count you are about to quote means what you think: three boundary tiers, a
`grid` class, and a `site` class all answer to the same `admin_level` values.

If you find yourself running the same query more than twice, add it to
`R/db_queries.R` so it becomes cacheable by `targets`.

---

## Reminders from the CDM contract

- **`mortality` is a percentage in `[0, 100]`.** Not a proportion.
  `98` means 98% mortality (susceptible).
- **`infection_rate` is a proportion in `[0, 1]`.** Not a percentage.
- **`coverage` on interventions is a percentage in `[0, 100]`.**
- **Rows with `identification_method_code = 'ESTIMATE'` are synthetic.**
  Excluded by default; include them with `include_estimated_cases: true`.
  In the default configuration the case table is empty, so the flag changes
  nothing until the expansion is enabled.
- **Null sentinels.** Nullable columns in natural keys store `''` or
  `-1.0` instead of `NULL`:

  | Table | Column | Sentinel |
  |---|---|---|
  | `fact_vector_observation` | `life_stage`, `sex`, `collection_method` | `''` |
  | `fact_insecticide_resistance` | `concentration` | `-1.0` |
  | `fact_intervention` | `intervention_type` | `''` |
  | `fact_disease_case` | `case_status`, `age_group`, `sex` | `''` |

  Two keys are handled by in-batch collapse instead:
  `fact_disease_burden.pathogen_species` and `dim_location.location_code`.
  In R, treat `''` and `-1.0` as `NA` for analysis purposes.

- **`dim_time.date_id` is a string, not a `Date`.** Fact tables join to it
  via `date_id`. Let the query planner use the string column directly.

- **Grid cells are not administrative units.** They carry
  `location_class = 'grid'` and an `admin_level` that names the tier
  containing them. Never filter on `admin_level` when you mean the class.

- **`dim_source` identifies a product, not a file.** A product delivered as
  eight files has one `source_code` and one `version`, so a per-file question
  cannot be answered from the database.