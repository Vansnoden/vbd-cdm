# Analysis modules

Each module lives in `R/analysis_*.R`. They are pure functions: input
tibbles, output lists. The corresponding plot function lives in the same
file.

Every module states, in its result, whether a coefficient is *estimable*
before it reports one. A module that returns `insufficient = TRUE` has
refused to estimate and says why; a plot function receiving that result
writes no figure and warns. Treat the refusal as a result, not as an error.

---

## `analysis_vector_seasonal`

**Function:** `analyze_vector_seasonal(vectors, value_col = NULL)`
**Target:** `vector_seasonal`
**Figure:** `plot_vector_seasonal(result, study_name, out_dir)`

Species composition and seasonal patterns of vector abundance.

| Output | Description |
|---|---|
| `composition` | per-species total counts and share, sorted descending |
| `monthly` | climatological monthly mean (all species pooled) |
| `monthly_by_species` | monthly mean by species |
| `yoy` | year-over-year monthly means (empty tibble if one year) |
| `value_col` | the abundance column actually used |
| `n_observations` | row count of the input |
| `n_species` | distinct species count |

The `value_col` is auto-detected in this order: `count`, then
`density_per_trap`, then the first column of the input. The function
returns `list(error = "...")` only when the input is `NULL` or empty; a
missing `count` column is not an error, it just triggers the fallback.

**Figure:** four-panel (composition bar, monthly climatology, monthly by
species, year-over-year). When only one year of data is present, the
fourth panel is an empty placeholder titled *"Year-over-year (single year
of data)"*.

**Caveat carried into the paper.** `n_observations` is the row count of the
analysis frame, which is an aggregate of the fact table. `density_per_trap`
is empty in every build to date, so the detected column is always `count`,
and a collection with a null `count` is dropped by the aggregation rather
than treated as zero. Report the dropped count; in the case study 42 of 128
collections carry no abundance value.

---

## `analysis_vector_climate`

**Function:**
```r
analyze_vector_climate(
  vectors,
  environment_cells = NULL,
  site_grid         = NULL,
  environment       = NULL,
  vector_col        = NULL,
  climate_variables = NULL,
  group_cols        = NULL,
  aggregation       = c("monthly", "weekly", "daily"),
  max_lag           = 3L,
  min_n             = 24L,
  min_sites         = 3L,
  fdr_correct       = TRUE
)
```
**Target:** `vector_climate`
**Figure:** `plot_vector_climate(result, study_name, out_dir)`

Two modes, chosen by which arguments are supplied.

**Per-site mode** — pass `environment_cells` (long format, from
`query_environment_cells()`) and `site_grid` (from `assign_site_grid()`).
Vectors are joined to their cells, so the estimand is a correlation *within*
a grid cell and cells are the replicates. This is the mode the pipeline
uses and the only mode that supports a per-cell coefficient.

**Pooled mode** — pass `environment` (wide, from `query_environment()`).
The climate series is a spatial mean, so the two series share no spatial
support. Supported for backwards compatibility; every result is labelled
`support = "pooled_spatial_mean"`.

Passing neither is an error. Passing both is allowed and per-site wins.

| Output | Description |
|---|---|
| `correlations` | r per climate variable, with Bartlett-adjusted p and 95% CI |
| `lag_correlations` | r at lags 0...`max_lag` |
| `optimal_lags` | the lag maximising r, per variable |
| `site_correlations` | per-cell r, one row per cell-variable pair |
| `site_summary` | per-variable median, quartiles and share-negative over cells |
| `seasonal` | monthly means normalised to [0, 1], both series |
| `envelope` | mean +/- SD abundance within deciles of each climate variable |
| `by_group_correlations` | per-species correlations (pooled support) |
| `merged_data` | the aggregated, joined panel |
| `support` | `"per_site"` or `"pooled_spatial_mean"` |
| `insufficient` | logical; `TRUE` means no coefficient is reported |
| `insufficient_reason` | a sentence naming the binding constraint |
| `temporal_bound` | logical; sampling periods < `min_n` |
| `coverage_bound` | logical; joined cells < cells with vectors |
| `summary` | counts, date range, thresholds, both bounds |

**Aggregation.** Vectors and environment are aggregated to a common period
before joining. The vector side sums when the column is `count` and
averages otherwise; precipitation variables (`tp`, `precipitation`,
`rainfall_total`) are **summed** on the climate side and everything else is
**averaged**.

**p-value basis.** Correlations use the Pearson r but a p-value computed
from a **Bartlett effective sample size**, because monthly abundance and
monthly rainfall are both serially correlated. `n_effective` is reported
alongside `n`, and `p_naive` retains the uncorrected value for comparison.
Reporting the naive p-value on serially correlated monthly data overstates
the information by a factor of two or more.

**FDR correction.** Benjamini-Hochberg across all lag-variable pairs, with
the number of tests recorded in `n_tests` on every row. When no test
survives, `p_adj` clamps at 1 and the table shows it.

**Optimal lag selection.** `optimal_lags` picks the lag with the highest
`r`, *not* the lag with the smallest p-value. These differ when sample sizes
vary across lags.

### The two bounds

Estimability is decided by two independent conditions, both measured and
both returned:

| Bound | Condition | Relieved by |
|---|---|---|
| `temporal_bound` | distinct sampling periods in the vector series < `min_n` | more sampling occasions |
| `coverage_bound` | cells carrying both streams < cells carrying vectors | a wider climate footprint |

The temporal bound is checked first and named first, because it is the one
that cannot be fixed by acquiring more climate data: if the survey used 22
occasions, no cell can accumulate 23 paired months however complete the
environment surface becomes. A reason string that named only coverage
would imply the opposite.

When `insufficient = TRUE`, `correlations` and `lag_correlations` carry
`NA` rather than a number, `optimal_lags` is empty, and the plotting
function writes no figure. The `summary` fields still populate, so a
consumer can read the support actually achieved.

### Worked refusal

The case study returns `insufficient = TRUE` with 22 sampling periods
against `min_n = 24`, one cell short. The other bound compounds it: 5 of
the 64 vector cells carry climate, giving 2 joined cells and 3 paired
site-months. Both are reported; neither is relieved by lowering the
threshold, because 22 paired observations cannot separate a climate
response from seasonal structure.

**Figure:** a correlation summary bar chart, plus one four-panel figure
per climate variable:

1. Scatter with loess fit and `r` / `p` / `n_eff` annotation.
2. Lag correlation curve with 95% CI ribbon.
3. Climate envelope (deciles of the exposure vs. mean abundance, +/- 1 SD).
4. Seasonal overlay — both series normalised to [0, 1].

A per-cell distribution histogram is written to
`<study_name>_vector_climate_sites.png` when at least one cell reaches
`min_n`. Pooled figures are suppressed entirely when `insufficient = TRUE`,
and the chunk emits the reason instead, so an empty section cannot be read
as a null result.

---

## `analysis_vector_burden`

**Functions:** `analyze_vector_burden(vectors, site_grid, burden,
vector_col = NULL, min_cells = 5L)`, `build_vector_burden_panel(...)`
**Target:** `vector_burden`
**Figure:** `plot_vector_burden(result, study_name, out_dir)`

Vector abundance against modelled burden, at cell-year grain. This is the
one joint analysis the inventory supports in the case study, because the
vector stream intersects burden on 62 of its 64 cells while intersecting
climate on only 2.

Burden is annual and collections are occasional, so the shared unit is the
**cell-year**. Abundance enters as the **mean count per collection** within
a cell-year, not the sum, so a cell with twelve trap nights is not ranked
above one with two for effort alone.

| Output | Description |
|---|---|
| `panel` | one row per cell-year, with abundance, counts and `cases_mean` |
| `coverage` | cells with vectors, with burden, with both, with vectors only |
| `by_year` | within-year Spearman rho, cells available, cells used |
| `pooled` | rho over all usable cell-years, labelled descriptive |
| `sufficient` | logical; `TRUE` if any year reached `min_cells` |
| `reason` | why no year reached it, with the largest year's count |
| `summary` | panel rows, cells, years, reportable years, thresholds |

**Primary estimator.** Within-year rank correlation across cells, because
each cell contributes exactly once per year and the estimate therefore
carries no repeated-measures inflation. `pooled` counts a cell sampled in
four years four times; it is reported beside the by-year table and labelled
`descriptive only` everywhere it appears.

**Interpretation guard.** Sign disagreement across years is the finding,
not a footnote. When the reportable years disagree, no single effect is
estimable and the per-year values are the result. Averaging them into the
pooled figure conceals the disagreement rather than summarising it, and the
module's `summary` says so explicitly.

**Known confounding, reported rather than corrected.** The years that fail
the cell threshold are usually the years with the highest proportion of
missing abundance values, so a per-year comparison of rho conflates
temporal variation with selection on data availability. The module reports
`cells` and `n_used` per year, which makes the gap visible; it does not
adjust for it.

**Figure:** two panels. Left, cell-year scatter by year on a pseudo-log
scale so that cell-years with zero modelled cases stay visible — a plain
log scale would drop them and imply no cell went without transmission.
Right, within-year rho as bars annotated with the cells available in that
year, with years below threshold drawn as gaps rather than as zero.

---

## `analysis_resistance`

**Function:** `analyze_resistance(resistance)`
**Target:** `resistance_summary`
**Figure:** `plot_resistance(result, study_name, out_dir)`

WHO-threshold classification of insecticide resistance tests.

| Output | Description |
|---|---|
| `status_by_class` | count and share of each status per chemical class |
| `mortality_by_insecticide` | mean and SD mortality per insecticide, sorted ascending |
| `temporal` | yearly mean mortality |
| `n_observations` | row count of the input |
| `n_insecticides` | distinct insecticide names |

**WHO thresholds** (mortality percentage):

| Category | Threshold |
|---|---|
| Susceptible | >= 98% |
| Suspected Resistance | 90-97.99% |
| Resistant | < 90% |

The thresholds are applied by `scripts/fix_resistance_status.py` and by
`DataConsolidator._compute_resistance_status()` on the Python side, not
computed here. This module only summarises what is already in
`fact_insecticide_resistance.resistance_status`.

**Denominators you must report.** `status_by_class` sums to the number of
records carrying a *status*, which can be far below `n_observations`. In the
case study that is 63 of 186 study-area assays. Every share in this module
is over the classified subset, so quoting one without the denominator
overstates coverage.

**Single-year data.** When `temporal` has one row, no trend is estimable.
The figure panel reports that absence rather than drawing a line through a
single year, and `plot_resistance` guards on `nrow(result$temporal) > 1`.

**Figure:** three-panel (status stack, mortality by insecticide with error
bars, temporal trend). The dashed reference lines are the 98% (green) and
90% (red) WHO thresholds. Mortality error bars are clamped to `[0, 100]`.

---

## `analysis_bionomics`

**Function:** `analyze_bionomics(bionomics)`
**Target:** `bionomics_summary`
**Figure:** `plot_bionomics(result, study_name, out_dir)`

Categorical distributions of four bionomic traits:

| Output key | Underlying column |
|---|---|
| `feeding` | `feeding_preference` |
| `biting_loc` | `biting_location` |
| `resting` | `resting_behavior` |
| `larval` | `larval_site_type` |

Each is a tibble with `value`, `n`, `share`. A missing column, or a
column whose values are all `NA` or `""`, produces an empty tibble - not
an error. The function returns `list(error = "...")` only when the input
is `NULL` or empty.

**Denominators differ by trait.** Each distribution is over the records that
*state* that trait, so the four `n` columns need not agree with each other
or with `n_observations`. In the case study, feeding, biting location and
resting each cover all 82 records whereas larval habitat covers 12. A share
quoted without its own denominator overstates coverage.

**Figure:** four-panel bar chart. Panels with no data render as a blank
titled panel rather than aborting the figure.

---

## `analysis_intervention`

**Functions:** `analyze_intervention_summary(interventions)`,
`analyze_intervention_impact(interventions, outcome, outcome_col, ...)`
**Targets:** `intervention_summary`, `intervention_burden`, `intervention_vector`
**Figures:** `plot_intervention_summary(...)`, `plot_intervention_impact(...)`

Two descriptive analyses. The summary tabulates intervention types, coverage,
and temporal distribution. The impact analysis is a pre/post event study:
for each intervention start date, it compares the mean outcome in the
`window_months` before against the same window after, aligned as an
event-study curve.

**Not a causal estimate.** There is no control group, no counterfactual, and
no adjustment for seasonality beyond the symmetry of the before/after
windows. It answers "did the outcome change around intervention dates",
not "did the intervention cause the change".

`fact_intervention` is schema-reserved and carries no rows in the default
configuration, so both functions return `list(error = "No intervention data
available.")` and both figures are absent. That is the expected outcome, not
a failure.

---

## `analysis_seasonal`

**Function:** `analyze_seasonal(cases, value_col = "case_count")`
**Target:** `seasonal`
**Figure:** `plot_seasonal(result, study_name, out_dir)`

**Contextual analysis** - operates on case data, not vector data. Returns
`list(error = "Not enough data for seasonal analysis.")` when fewer than
two case rows are present.

| Output | Description |
|---|---|
| `monthly` | mean / SD / n per calendar month, pooled across years |
| `yoy` | monthly means per year (empty tibble if one year) |
| `decomposition` | `stats::decompose()` of the monthly time series, or `NULL` |

**Decomposition.** The function first aggregates cases to a monthly
total, then builds a `ts()` with `frequency = 12`. It requires at least
24 monthly observations to attempt a decomposition; otherwise the
`decomposition` element is `NULL`.

**Why this is empty by default.** `fact_disease_case` holds no rows in the
evaluated configuration, because populating it requires expanding the burden
surface to daily rows at admin3 grain, which the expansion guard declines.
So this module returns its error and no figure is written. If it is ever
populated by expansion rather than by observation, the series is a
kernel, not an observation: its seasonal amplitude reproduces the kernel's
own factors and carries no epidemiological content.

**Figure:** two-panel (climatological monthly bar with SD error bars,
year-over-year line). When fewer than two years of data are present, the
second panel is an empty placeholder titled *"Year-over-year
(insufficient data)"*.

---

## Scaffolds

Three modules are scaffolded but **not wired into `_targets.R`**. They
are documented here for completeness. To activate one, see
[Pipeline → extending](pipeline.md#extending).

### `analysis_glm.R::analyze_negbin_glm`

```r
analyze_negbin_glm(cases, environment, offset_population = NULL)
```

Negative-binomial GLM of case counts on `t2m`, `tp`, and month fixed
effects. Optional population offset via `offset_population`.

Returns `model`, `coefficients` (from `broom::tidy()`), `aic`, `theta`,
and `dispersion`. Note: for a `MASS::glm.nb` fit, the dispersion element
is `1/theta`, not a separate dispersion estimate. Consider using
`theta` directly.

### `analysis_dlnm.R::analyze_dlnm`

```r
analyze_dlnm(cases, environment, max_lag_months = 6)
```

Distributed-lag non-linear model for delayed climate effects. Uses
`dlnm::crossbasis` with natural-spline bases on both the exposure and
lag dimensions, and `MASS::glm.nb` for the outcome model. Returns
`model`, `pred_temp`, and `pred_rain` (both `crosspred` objects).

**Known bug:** `plot_dlnm()` calls `ggplot2::ggsave()` on a base R plot
produced by `dlnm::plot.crosspred()`. `ggsave` cannot capture base plots,
so the output PNG is empty. To fix, wrap the plot in a device:

```r
png(path, width = 8, height = 5, units = "in", res = 300)
dlnm::plot.crosspred(dlnm_fit$pred_temp, "overall")
dev.off()
```

See [Troubleshooting → DLNM](troubleshooting.md#dlnm-plot-is-empty).

### `analysis_inla.R::analyze_inla`

```r
analyze_inla(cases, locations, adjacency_file)
```

Spatial BYM2 model via INLA. Fits a negative-binomial model with a
`rw1` month effect and a `bym2` spatial random effect.

**Known bug:** the formula declares two `f(month_id, ...)` terms - one
`rw1` and one `ar1` - on the same variable. INLA rejects this because a
single variable can carry only one `f()` term per formula. Merge into a
single term or use a different variable for the second effect.

See [Troubleshooting → INLA](troubleshooting.md#inla).

---

## A note on purity

Every `analyze_*` function:

- Takes tibbles as input.
- Returns a list (or tibble) as output.
- Never reads a file, never connects to the database, never writes
  output, never calls `set.seed()`.

This contract is what makes the `targets` cache correct. If you break
it - for example, by having an analysis read a CSV it "just needs" -
`targets` will cache a result that depends on something it cannot see,
and the cache will go stale without warning. Every I/O operation belongs
in `R/db_queries.R` (reads) or in the `plot_*` functions (writes).

`assign_site_grid()` in `R/spatial_join.R` follows the same rule: it takes
two tibbles of centroids and returns a tibble. The centroids come from
`query_location_centroids()` in `db_queries.R`, so the join itself reads
nothing.