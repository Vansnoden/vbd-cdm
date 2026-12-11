# Configuration

All configuration lives in `config.yml` at the project root. The file has
**two top-level blocks**:

- `vbd-cdm-analysis:` — what to analyse.
- `database:` — where the CDM lives.

The file is read directly by `yaml::read_yaml()` via helpers defined in
`R/config.R`:

| Helper | Used for |
|---|---|
| `read_cfg(key)` | A required key from `vbd-cdm-analysis:`. Aborts if missing. |
| `read_cfg_opt(key, default)` | An optional key. Returns `default` on failure. |
| `read_db_block()` | The whole `database:` block, resolved by `resolve_database()`. |

> **The `config` package is not used.** Its `config::get()` requires a
> top-level `default:` fallback block, which conflicts with the two-block
> layout the project needs. Do not add `default:` back.

> **One file, one study.** `config.yml` describes a single study. Running
> two study areas simultaneously means two project checkouts, two
> databases, and two `targets` caches. There is no built-in multi-study
> support.

---

## Full reference

```yaml
vbd-cdm-analysis:
  study_name: "Case Study"

  countries: ["KE"]

  # The study area is a set of boundary units at ONE tier, expanded downward.
  # `admin_level` names a TIER: admin0, admin1, admin2 or admin3. A location
  # CLASS (boundary, grid, site, occurrence) is rejected here.
  study_area:
    admin_level: "admin1"
    names: ["Siaya", "Busia", "Bungoma", "Kakamega", "Kisumu", "Nandi", "Vihiga"]

  # Alternative to study_area.names: a bare name list with no tier filter.
  # Do not set both.
  # locations: ["Siaya", "Kisumu"]

  start_year: 2015
  end_year:   2025

  diseases: ["ALL"]

  include_estimated_cases: false

  env_variables: ["t2m", "tp"]

  species_filter: ["Anopheles gambiae", "funestus group"]

  max_lag_months: 6
  output_dir: "outputs/analysis"

  # Numeric policy. Kept outside `cfg` so a threshold change invalidates the
  # analysis targets only, not every extraction query.
  vector_climate_min_n: 24
  vector_climate_min_sites: 3
  grid_match_max_distance_km: 10
  vector_burden_min_cells: 5

database:
  sqlite:
    db_path: "../data-integration/vbd_cdm.db"
```

Every key shown above is passed to `new_analysis_config()` at the top of
`_targets.R`, except the four policy keys, which are read into `vc_opts`
and `vb_opts`. The YAML key name is always the same as the field name.

---

## Key-by-key notes

### `study_name`

Used verbatim in figure titles and file names, and in the report title.
Keep it short, human-readable, and filesystem-safe. Avoid `/`, `:`, and
whitespace.

### `countries`

A list of ISO alpha-2 codes. Passed to `resolve_location_ids()`, which
uppercases each element and matches `dim_location.country_code` exactly.

- `["ALL"]`, `["all"]`, `["*"]`, `[]`, and a missing key all mean "no
  country filter". `normalize_all_list()` collapses them to `NULL`.
- Mixing `"ALL"` with explicit values (`["ALL", "KE"]`) aborts.

`country_code` is assigned by the consolidation phase from a code, then a
name, then a centroid. It is **independent** of the parent chain, so a row
can match this filter and still be invisible to `study_area`. See
[Data access → Two ways to scope a query](data-access.md#two-ways-to-scope-a-query).

### `study_area`

The preferred way to define a study. Two keys:

| Key | Meaning |
|---|---|
| `admin_level` | The **tier** the named units sit at: `admin0`, `admin1`, `admin2` or `admin3`. A location *class* (`boundary`, `grid`, `site`, `occurrence`) is rejected with a message saying so, because filtering on a class name answers a different question. |
| `names` | Exact or substring matches on `dim_location.name` at that tier. |

The matched units are then **expanded downward** through
`parent_location_id`, so naming seven admin1 units yields every admin2,
admin3, site, occurrence and grid cell beneath them. In the case study that
is 959 location rows and 849 grid cells.

The distinction between tier and class matters when reading any count out of
this pipeline. `admin_level = 'admin1'` here means "the tier of the units I
am naming", not "the kind of row I want back".

`study_area` and `locations` are alternatives. Setting both is an error.

### `locations`

A bare list of location names with no tier filter, matched against
`dim_location.name` exactly or as a substring. It does **not** expand
downward in the same controlled way, so it is retained only for
compatibility with configs written before `study_area` existed.

**Abort conditions:**

- Zero rows match -> abort, printing the resolved filter values.
- More than 20 rows match -> a warning. This usually means a substring now
  matches far more than intended.

Prefer `study_area`. A bare `locations` list can match rows at several tiers
at once, which makes the unit of the resulting counts ambiguous.

### `start_year` and `end_year`

Inclusive. Applied to `dim_time.year` via `.year_filter()` in `db_queries.R`.
Every fact query that joins `dim_time` respects them.

`fact_disease_burden` has its own `year` column and no `dim_time` join, so it
is filtered on that column directly.

The resolver does **not** verify that data exist in the range. Check the QA
report for actual coverage.

### `diseases`

A list of `dim_disease.disease_code` values. Passed to `query_cases()` and
`query_burden()` via `.disease_filter()`.

- `["ALL"]` (or `[]`, or absent) means "no disease filter".
- It does **not** affect vector, environment, resistance, or bionomics
  queries — those tables are disease-agnostic in the CDM.

Run `SELECT disease_code, disease_name FROM dim_disease;` — the codes in the
evaluated build are species-qualified (`MAL_PF`), not `MAL`.

### `include_estimated_cases`

Boolean. Controls whether `query_cases()` includes rows with
`identification_method_code = 'ESTIMATE'`.

- **`false`** — the filter is `AND c.identification_method_code <> 'ESTIMATE'`,
  so only observed cases are returned.
- **`true`** — no filter; estimated rows are included.

The `'ESTIMATE'` rows are synthesised on the Python side by
`scripts/fix_cases.py` and `consolidation.expand_burden_to_daily()` from
yearly burden estimates. They are not observations.

**Only set this to `true` if you understand the difference.** An expanded
series reproduces the seasonal factors of the expansion kernel, so any
seasonality it displays is a property of the kernel rather than of malaria
transmission.

The default configuration leaves `fact_disease_case` empty altogether, because
the expansion guard declines an allocation of the size the burden surface
implies. Setting this flag does not create rows; it only decides whether they
would be read if they existed.

### `env_variables`

A list of `fact_environment.variable` values. Passed to
`query_environment_cells()` and `query_environment()`.

**The names must match exactly what the ETL wrote.** The Python side
recognises:

```
2t, t2m, tp, d2m, rh, ndvi, evi, lst_day, lst_night,
temperature_mean, temperature_min, temperature_max,
rainfall_total, relative_humidity, aridity_index,
potential_breeding_sites
```

Both `2t` and `t2m` are listed because a raw ERA5 `.nc` keeps the short name
while a clipped file produced with `--rename-t2m` writes `t2m`. They are the
same physical quantity. The engine contract documents this; if you need both
spellings in one run, list both and accept that the pivot will produce two
columns.

To check what is actually stored:

```sql
SELECT variable, COUNT(*) FROM fact_environment GROUP BY variable;
```

Adding a variable requires no change here, but the analysis only detects it
automatically in pooled mode. In per-site mode the variables come from the
long-format `variable` column, so a new variable appears as soon as the ETL
writes it and you add it to this list.

### `species_filter`

A list of species names, matched **exactly, case-insensitively**, against
`dim_vector.species_name` in `query_vectors()`.

- Each element must match at least one species name. If an element matches
  nothing, the query aborts with the list of what is actually available.
- `["All"]`, `[]`, or a missing key disables the filter entirely.
- The canonical form is the full binomial (`"Anopheles gambiae"`), because
  the Python consolidation step runs `_normalize_species_name()` before
  writing `dim_vector`. The names in the database are the canonicalised
  forms, not the raw source labels.

The evaluated config also uses `"funestus group"`, which is the label the
species normaliser produces for the *An. funestus* complex. Check the actual
list before editing:

```sql
SELECT vector_code, species_name FROM dim_vector ORDER BY species_name;
```

### `max_lag_months`

Integer. Passed to `analyze_vector_climate()` as `max_lag`, which caps the
lag-correlation curve. Lag is measured in the aggregation unit, so with
`"monthly"` a value of 6 produces lags 0 through 6.

Six months is a reasonable default for *Anopheles*: it covers the sporogonic
cycle (roughly 10-14 days at tropical temperatures) plus vector development
and population dynamics. Note that the lag curve is only informative when
the temporal bound is clear; in the case study it is not, so no lag curve is
produced at all.

### `vector_climate_min_n`

Integer, default 24. The minimum number of paired periods a correlation may
be computed from. Below it, `analyze_vector_climate()` reports
`insufficient = TRUE` and no coefficient.

Twenty-four is chosen so that a monthly series needs two full years of
paired observations. Lowering it produces numbers, not information: at 12
paired months a correlation cannot separate a climate response from seasonal
structure, so a lower threshold would manufacture results.

### `vector_climate_min_sites`

Integer, default 3. The minimum number of cells that must reach `min_n`
before a *per-cell* coefficient is reported. Below it, the per-cell summary
is empty and the reason says so.

This is a separate threshold from `min_n` because one well-sampled cell is
not a per-cell estimate — it is a single series with a cell label. Three is
the minimum at which a distribution of within-cell correlations can be
described.

### `grid_match_max_distance_km`

Numeric, default 10. The radius within which a sampling site is paired to a
grid cell. Sites farther than this from every cell are dropped, with the
count logged.

Ten kilometres is roughly two ERA5-Land pixels. A larger radius would pair
sites to cells whose climate is not the climate the mosquitoes experienced;
a smaller one would leave sites unpaired where the grid is coarse. The
case study's maximum observed pairing distance is 4.08 km, so this ceiling is
not binding there.

### `vector_burden_min_cells`

Integer, default 5. The minimum number of cells a single year must contain
before that year's within-year rank correlation is reported.

Five is the smallest count at which a rank correlation has any resolution:
with four points, rho can take only a handful of values. Years below it are
reported as `reportable = FALSE` with their cell count, rather than silently
omitted.

### `output_dir`

Where figures, data, and reports are written. Created by `_targets.R` if
missing, along with `figures/`, `data/`, and `reports/` subdirectories.

If omitted, `_targets.R` falls back to `"outputs/analysis"`.

---

## The `database:` block

Read as a whole by `read_db_block()` and resolved by `resolve_database()`
into `list(db_path = …, db_url = …)`.

Resolution priority:

1. **`postgres:`** — if present and complete (`host`, `port`, `username`,
   `password`; `dbname` defaults to `"vbd_cdm"`), builds a
   `postgresql://user:pw@host:port/dbname` URL. `db_url` is set;
   `db_path` is `NULL`.
2. **`sqlite:`** — `db_path` from `sqlite.db_path`. `db_url` is `NULL`.
3. **`DATABASE_URL` env var** — fallback when neither block is set.
4. **Neither** — both fields are `NULL`, and `cdm_connect()` falls back
   to `SQL_LITE_DB_NAME`.

If both `postgres:` and `sqlite:` are present, postgres wins.

The SQLite path is resolved relative to the project root via
`here::here()`, **not** the working directory.

---

## Environment variables

### `DATABASE_URL`

Standard URL. Checked **after** an explicit `db_path` or `db_url` from
`config.yml` and **before** `SQL_LITE_DB_NAME`.

- `sqlite:///absolute/path/to/vbd_cdm.db`
- `postgresql://user:password@host:port/dbname`

### `SQL_LITE_DB_NAME`

Filename only. Checked as a last resort, looked up in
`<project_root>/` then `<project_root>/../`. The default is `vbd_cdm.db`.
Note the misspelling — `SQL_LITE_DB_NAME`, not `SQLITE_DB_NAME`. The Python
side uses the same spelling.

> `R_CONFIG_ACTIVE` is **not** supported. The `config` package is not used
> anywhere in this pipeline.

---

## Config invalidation

`cfg` is constructed once, at the top of `_targets.R`, and referenced by
nearly every target. `targets` hashes `cfg` as a global object, so **any
change to any key invalidates every target that references `cfg`**.

The four policy keys are the exception: they are read into `vc_opts` and
`vb_opts`, which only the analysis and pairing targets reference.

| Target | Reads `cfg`? | Reads `vc_opts` / `vb_opts`? |
|---|---|---|
| `locations`, `grid_locations` | yes | no |
| `location_centroids` | yes | no |
| `site_grid` | no | `vc_opts` |
| `site_grid_validated` | no | `vc_opts` |
| `site_grid_summary` | no | no |
| `vectors`, `environment_cells`, `environment`, `resistance`, `bionomics`, `cases`, `burden`, `interventions` | yes | no |
| `qa` | yes | no |
| `vector_seasonal` | no | no |
| `vector_climate` | yes | `vc_opts` |
| `vector_burden` | no | `vb_opts` |
| `resistance_summary`, `bionomics_summary`, `seasonal` | no | no |
| All `fig_*` | yes | no |
| `analysis_results` | yes | no |
| Reports | yes | no |

**Practical consequence.** Changing `study_name` invalidates every target that
reads `cfg`, including the extraction queries, even though `study_name` has no
effect on any SQL. Changing `vector_climate_min_n` invalidates only
`vector_climate`, `fig_vector_climate`, `analysis_results` and the report
chain.

**For now:** expect a study-level config change to trigger a full rebuild.

---

## Validating a config change

```r
source("R/config.R")
source("R/db.R")
source("R/db_queries.R")

db <- resolve_database(read_db_block())

cfg <- new_analysis_config(
  study_name    = read_cfg("study_name"),
  countries     = read_cfg_opt("countries"),
  locations     = read_cfg_opt("locations"),
  study_area    = read_cfg_opt("study_area"),
  start_year    = read_cfg("start_year"),
  end_year      = read_cfg("end_year"),
  diseases      = read_cfg_opt("diseases"),
  env_variables = read_cfg("env_variables"),
  max_lag_months = read_cfg("max_lag_months"),
  db_path       = db$db_path,
  db_url        = db$db_url
)

# 1. Does the DB connect?
con <- cdm_connect(cfg$db_path, cfg$db_url)
DBI::dbDisconnect(con)

# 2. Do the locations resolve, and at what classes?
locs <- resolve_location_ids(
  countries   = cfg$countries,
  locations   = cfg$locations,
  admin_level = cfg$admin_level,
  db_path     = cfg$db_path,
  db_url      = cfg$db_url,
  descendants = TRUE
)
print(nrow(locs))
print(table(locs$location_class, locs$admin_level, useNA = "ifany"))

# 3. Does the grid resolve?
grid <- resolve_grid_location_ids(
  countries   = cfg$countries,
  locations   = cfg$locations,
  admin_level = cfg$admin_level,
  db_path     = cfg$db_path,
  db_url      = cfg$db_url
)
print(nrow(grid))

# 4. Do the environment variables exist?
con <- cdm_connect(cfg$db_path, cfg$db_url)
DBI::dbGetQuery(con, "SELECT variable, COUNT(*) n
                      FROM fact_environment GROUP BY variable")
DBI::dbDisconnect(con)

# 5. Do the species names exist?
con <- cdm_connect(cfg$db_path, cfg$db_url)
DBI::dbGetQuery(con, "SELECT vector_code, species_name FROM dim_vector ORDER BY 1")
DBI::dbDisconnect(con)
```

Step 2 is the one worth reading closely. `table(location_class, admin_level)`
shows immediately whether a study area resolved as a set of boundary units at
one tier or as a mixture, and a mixture usually means `admin_level` was given
a class name or `locations` was used instead of `study_area`.

Steps 4 and 5 must return at least one row per requested value, or the
pipeline will abort at the extraction stage.

---

## Common pitfalls

**`study_area.admin_level: "boundary"`.** Rejected at config load. That is a
location *class*; the key takes a *tier* (`admin1`). The error message says
which is which.

**`study_area` and `locations` both set.** Rejected at config load. They are
alternatives.

**`countries: ["Kenya"]`.** The R-side resolver runs `toupper()` on each
element and matches `country_code` exactly, so `"Kenya"` becomes `"KENYA"`
and matches nothing. Use `["KE"]`.

**A count that looks plausible but is wrong.** `WHERE admin_level = 'admin3'`
in raw SQL returns wards, sites and grid cells together. Counting
administrative units requires `location_class = 'boundary'`. The pipeline's
resolvers do this correctly; hand-written SQL often does not.

**`start_year: 2019` on a database that starts in 2020.** No error. The
extraction returns 2020-onwards.

**`env_variables: ["temperature"]` on a database that stores `t2m`.** The
query returns zero rows for that variable and the pivot produces an all-`NA`
column.

**`diseases: ["malaria"]` instead of `["MAL_PF"]`.** The filter matches
`disease_code` exactly.

**`species_filter: ["gambiae"]`.** Exact, case-insensitive, not substring.
Use the full canonical name.

**`vector_climate_min_n: 12`.** The pipeline will report correlations where
it previously refused. That is not a bug fix; it is a lower evidentiary bar.
If a reader asks what changed, the answer is this line.