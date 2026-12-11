# R/analysis_vector_climate.R
#
# Vector-climate association analysis.
#
# Support matters more than the coefficient. A vector series pooled across
# every location and regressed on a mean over every grid cell is not an
# association between a population and its weather: the two series have
# different spatial supports, and month-to-month variation in either is
# mostly the shape of the study area.
#
# Two modes:
#   per_site  vectors paired to their own grid cell via assign_site_grid().
#             The estimand is r within a cell; cells are the replicates.
#   pooled    legacy spatial-mean mode. Labelled, never pooled into a single n.
#
# p-values use the Bartlett effective sample size, because monthly abundance
# and monthly rainfall are both serially correlated and the naive n overstates
# the information by a factor of two or more.

# ---------------------------------------------------------------------------
# Internal helpers: estimation
# ---------------------------------------------------------------------------

#' Bartlett effective sample size for two serially correlated series
#' @noRd
.effective_n <- function(x, y, min_n) {
  n <- length(x)
  if (n < max(4L, min_n)) return(n)
  rx <- stats::cor(x[-1], x[-n], use = "complete.obs")
  ry <- stats::cor(y[-1], y[-n], use = "complete.obs")
  if (!is.finite(rx)) rx <- 0
  if (!is.finite(ry)) ry <- 0
  rho <- rx * ry
  if (!is.finite(rho) || rho <= -1 || rho >= 1) return(n)
  max(3, n * (1 - rho) / (1 + rho))
}

#' Two-sided p-value for r at an effective sample size
#' @noRd
.p_from_r <- function(r, n_eff) {
  df <- n_eff - 2
  if (!is.finite(r) || df < 1) return(NA_real_)
  t <- r * sqrt(df / max(1 - r^2, 1e-12))
  2 * stats::pt(-abs(t), df = df)
}

#' Pearson correlation with a serially-adjusted p-value
#' @noRd
.safe_pearson <- function(x, y, min_n = 24L) {
  null <- list(r = NA_real_, p = NA_real_, p_naive = NA_real_, n = 0L,
               n_effective = NA_real_, lower = NA_real_, upper = NA_real_)
  if (length(x) != length(y) || length(x) == 0) return(null)
  
  ok <- stats::complete.cases(x, y)
  n  <- sum(ok)
  null$n <- as.integer(n)
  if (n < max(3L, min_n)) return(null)
  
  x_ok <- x[ok]
  y_ok <- y[ok]
  if (stats::sd(x_ok) == 0 || stats::sd(y_ok) == 0) return(null)
  
  ct <- tryCatch(stats::cor.test(x_ok, y_ok, method = "pearson"),
                 error = function(e) NULL)
  if (is.null(ct)) return(null)
  
  r <- unname(ct$estimate)
  n_eff <- .effective_n(x_ok, y_ok, min_n)
  z <- atanh(r)
  se <- 1 / sqrt(max(n_eff - 3, 1))
  
  list(r = r, p = .p_from_r(r, n_eff), p_naive = ct$p.value,
       n = as.integer(n), n_effective = round(n_eff, 2),
       lower = tanh(z - 1.96 * se), upper = tanh(z + 1.96 * se))
}

#' Auto-detect the vector abundance column
#' @noRd
.detect_vector_col <- function(df, preferred = c("count", "density_per_trap")) {
  for (col in preferred) if (col %in% names(df)) return(col)
  cli::cli_abort("No vector abundance column found in {.val {names(df)}}.")
}

#' Auto-detect numeric climate columns
#' @noRd
.detect_climate_vars <- function(env) {
  ignore <- c("date", "year", "month", "period", "location_id",
              "grid_location_id")
  names(env)[vapply(env, is.numeric, logical(1)) & !names(env) %in% ignore]
}

#' Choose the floor_date function for an aggregation level
#' @noRd
.floor_fun <- function(aggregation) {
  switch(aggregation,
         monthly = \(x) lubridate::floor_date(x, "month"),
         weekly  = \(x) lubridate::floor_date(x, "week", week_start = 1),
         daily   = \(x) as.Date(x),
         cli::cli_abort("Unsupported aggregation: {.val {aggregation}}"))
}

#' Precipitation is summed; everything else is averaged
#' @noRd
.is_rain_var <- function(v) v %in% c("tp", "precipitation", "rainfall_total")

#' Whether a frame carries a column, so an empty tibble is not indexed
#' @noRd
.has_col <- function(df, name) is.data.frame(df) && name %in% names(df)

# ---------------------------------------------------------------------------
# Internal helpers: aggregation
# ---------------------------------------------------------------------------

#' Aggregate vector observations to the period, keeping every grouping column
#' @noRd
.aggregate_vector <- function(vectors, aggregation, vector_col, group_cols,
                              unit_cols) {
  fun <- .floor_fun(aggregation)
  rule <- if (vector_col == "count") \(x) sum(x, na.rm = TRUE)
  else                        \(x) mean(x, na.rm = TRUE)
  
  by <- unique(c("period", unit_cols, group_cols))
  vectors |>
    dplyr::mutate(date = as.Date(.data$date), period = fun(.data$date)) |>
    dplyr::group_by(dplyr::pick(dplyr::all_of(by))) |>
    dplyr::summarise(value = rule(.data[[vector_col]]), .groups = "drop") |>
    dplyr::rename(date = "period")
}

#' Aggregate a long per-cell environment frame into one series per cell
#' @noRd
.aggregate_climate_cells <- function(environment_cells, aggregation,
                                     climate_vars) {
  fun <- .floor_fun(aggregation)
  environment_cells |>
    dplyr::filter(.data$variable %in% climate_vars) |>
    dplyr::mutate(date = as.Date(.data$date), period = fun(.data$date)) |>
    dplyr::group_by(.data$location_id, .data$period, .data$variable) |>
    dplyr::summarise(
      value = if (.is_rain_var(dplyr::first(.data$variable)))
        sum(.data$value, na.rm = TRUE) else mean(.data$value, na.rm = TRUE),
      .groups = "drop"
    ) |>
    tidyr::pivot_wider(id_cols = c(.data$location_id, .data$period),
                       names_from = .data$variable,
                       values_from = .data$value) |>
    dplyr::rename(grid_location_id = "location_id", date = "period")
}

#' Aggregate a wide spatial-mean environment frame
#' @noRd
.aggregate_climate_mean <- function(environment, aggregation, climate_vars) {
  fun <- .floor_fun(aggregation)
  environment |>
    dplyr::mutate(date = as.Date(.data$date), period = fun(.data$date)) |>
    dplyr::group_by(.data$period) |>
    dplyr::summarise(
      dplyr::across(dplyr::all_of(climate_vars),
                    \(x) mean(x, na.rm = TRUE), .names = "{.col}"),
      .groups = "drop"
    ) |>
    dplyr::rename(date = "period")
}

# ---------------------------------------------------------------------------
# Internal helpers: derived tables
# ---------------------------------------------------------------------------

#' Lag correlation curve for one climate variable in one spatial unit
#' @noRd
.lag_correlations <- function(merged, climate_vars, max_lag, min_n) {
  merged <- merged |> dplyr::arrange(.data$date)
  purrr::map(climate_vars, function(v) {
    purrr::map(0:max_lag, function(l) {
      res <- .safe_pearson(dplyr::lag(merged[[v]], n = l), merged$value, min_n)
      tibble::tibble(climate_variable = v, lag = as.integer(l), r = res$r,
                     p = res$p, p_naive = res$p_naive, n = res$n,
                     n_effective = res$n_effective,
                     ci_lower = res$lower, ci_upper = res$upper)
    }) |> purrr::list_rbind()
  }) |> purrr::list_rbind()
}

#' Mean +/- SD vector abundance within deciles of one climate variable
#' @noRd
.climate_envelope <- function(merged, clim_var, n_bins = 10L) {
  x <- merged[[clim_var]]
  breaks <- unique(stats::quantile(x,
                                   probs = seq(0, 1, length.out = n_bins + 1),
                                   na.rm = TRUE))
  if (length(breaks) < 3) return(tibble::tibble())
  merged |>
    dplyr::mutate(bin = cut(x, breaks = breaks, include.lowest = TRUE,
                            labels = FALSE)) |>
    dplyr::filter(!is.na(.data$bin)) |>
    dplyr::group_by(.data$bin) |>
    dplyr::summarise(bin_center = mean(.data[[clim_var]], na.rm = TRUE),
                     mean = mean(.data$value, na.rm = TRUE),
                     sd = stats::sd(.data$value, na.rm = TRUE),
                     n = dplyr::n(), .groups = "drop") |>
    dplyr::mutate(variable = clim_var)
}

#' Monthly pattern of both series, each normalised to [0, 1]
#' @noRd
.seasonal_pattern <- function(merged, climate_vars) {
  vars <- c("value", climate_vars)
  merged |>
    dplyr::mutate(month = lubridate::month(.data$date)) |>
    dplyr::group_by(.data$month) |>
    dplyr::summarise(dplyr::across(dplyr::all_of(vars),
                                   \(x) mean(x, na.rm = TRUE),
                                   .names = "{.col}"), .groups = "drop") |>
    tidyr::pivot_longer(-"month", names_to = "variable",
                        values_to = "value") |>
    dplyr::group_by(.data$variable) |>
    dplyr::mutate(value_norm = {
      mn <- min(.data$value, na.rm = TRUE)
      mx <- max(.data$value, na.rm = TRUE)
      if (!is.finite(mn) || !is.finite(mx) || mx == mn) rep(0.5, dplyr::n())
      else (.data$value - mn) / (mx - mn)
    }) |>
    dplyr::ungroup() |>
    dplyr::mutate(variable = ifelse(.data$variable == "value", "vector",
                                    .data$variable))
}

#' BH adjustment that records how many tests it saw
#' @noRd
.adjust_p <- function(tbl, column = "p") {
  if (nrow(tbl) == 0 || !column %in% names(tbl)) return(tbl)
  tbl$p_adj <- stats::p.adjust(tbl[[column]], method = "BH")
  tbl$n_tests <- sum(!is.na(tbl[[column]]))
  tbl
}

# ---------------------------------------------------------------------------
# Public: analyze_vector_climate
# ---------------------------------------------------------------------------

#' Vector-climate association analysis
#'
#' @param vectors           Output of query_vectors(); must carry location_id.
#' @param environment_cells Output of query_environment_cells(), long format.
#' @param site_grid         Output of assign_site_grid().
#' @param environment       Optional wide spatial-mean frame (legacy path).
#' @param vector_col        Abundance column; auto-detected when NULL.
#' @param climate_variables Climate columns; auto-detected when NULL.
#' @param group_cols        e.g. c("species_name").
#' @param aggregation       "monthly", "weekly" or "daily".
#' @param max_lag           Maximum lag in aggregation units.
#' @param min_n             Minimum paired observations for any correlation.
#' @param min_sites         Minimum cells reaching min_n before r is reported.
#' @param fdr_correct       Apply Benjamini-Hochberg to p.
#' @return A list; see the summary element for the support actually achieved.
#' @export
analyze_vector_climate <- function(vectors,
                                   environment_cells = NULL,
                                   site_grid         = NULL,
                                   environment       = NULL,
                                   vector_col        = NULL,
                                   climate_variables = NULL,
                                   group_cols        = NULL,
                                   aggregation       = c("monthly", "weekly",
                                                         "daily"),
                                   max_lag           = 3L,
                                   min_n             = 24L,
                                   min_sites         = 3L,
                                   fdr_correct       = TRUE) {
  aggregation <- match.arg(aggregation)
  
  if (is.null(vectors) || nrow(vectors) == 0)
    return(list(error = "No vector data available."))
  
  if (is.null(vector_col)) vector_col <- .detect_vector_col(vectors)
  if (!vector_col %in% names(vectors))
    return(list(error = glue::glue("Vector column '{vector_col}' not found.")))
  
  group_cols <- group_cols[group_cols %in% names(vectors)]
  max_lag    <- as.integer(max_lag)
  min_n      <- as.integer(min_n)
  min_sites  <- as.integer(min_sites)
  
  per_site <- !is.null(environment_cells) && !is.null(site_grid) &&
    all(c("location_id", "grid_location_id") %in% names(site_grid))
  
  if (!per_site && is.null(environment))
    return(list(error = paste0(
      "Neither a per-site pair (environment_cells + site_grid) nor a pooled ",
      "environment frame was supplied. Pass query_environment_cells() and ",
      "assign_site_grid() for a per-site analysis.")))
  
  if (is.null(climate_variables)) {
    climate_variables <-
      if (per_site) sort(setdiff(unique(environment_cells$variable), "value"))
    else .detect_climate_vars(environment)
  }
  if (length(climate_variables) == 0)
    return(list(error = "No numeric climate variables found."))
  
  # --- Build the paired panel ---------------------------------------------
  vec_base <- vectors
  if (per_site) {
    vec_base <- dplyr::inner_join(
      vectors,
      dplyr::select(site_grid, "location_id", "grid_location_id"),
      by = "location_id", relationship = "many-to-many"
    )
    unit_cols <- "grid_location_id"
  } else {
    unit_cols <- character()
  }
  
  vec_agg <- .aggregate_vector(vec_base, aggregation, vector_col, group_cols,
                               unit_cols)
  
  merged <- if (per_site) {
    clim_agg <- .aggregate_climate_cells(environment_cells, aggregation,
                                         climate_variables)
    dplyr::inner_join(vec_agg, clim_agg, by = c("grid_location_id", "date"))
  } else {
    clim_agg <- .aggregate_climate_mean(environment, aggregation,
                                        climate_variables)
    dplyr::inner_join(vec_agg, clim_agg, by = "date")
  }
  
  if (nrow(merged) == 0)
    return(list(error = paste0(
      "No overlapping periods between vector and climate data. Check the ",
      "year range and that site_grid pairs at least one site.")))
  
  # --- Per-unit estimation -------------------------------------------------
  estimate_unit <- function(frame) {
    cors <- purrr::map(climate_variables, function(v) {
      res <- .safe_pearson(frame$value, frame[[v]], min_n)
      tibble::tibble(climate_variable = v, r = res$r, p = res$p,
                     p_naive = res$p_naive, n = res$n,
                     n_effective = res$n_effective,
                     ci_lower = res$lower, ci_upper = res$upper)
    }) |> purrr::list_rbind()
    lags <- .lag_correlations(frame, climate_variables, max_lag, min_n)
    opt <- lags |>
      dplyr::filter(!is.na(.data$r)) |>
      dplyr::group_by(.data$climate_variable) |>
      dplyr::slice_max(order_by = .data$r, n = 1, with_ties = FALSE) |>
      dplyr::ungroup()
    list(correlations = cors, lag_correlations = lags, optimal_lags = opt)
  }
  
  n_pairs <- nrow(merged)
  n_units <- if (per_site) dplyr::n_distinct(merged$grid_location_id) else 1L
  
  # --- Site-level replicates ----------------------------------------------
  site_correlations <- tibble::tibble()
  if (per_site && n_units > 1) {
    site_correlations <- merged |>
      dplyr::group_by(.data$grid_location_id) |>
      dplyr::group_split() |>
      purrr::map(function(frame) {
        est <- estimate_unit(frame)
        dplyr::mutate(est$correlations,
                      grid_location_id = dplyr::first(frame$grid_location_id))
      }) |>
      purrr::list_rbind()
  }
  
  site_summary <- if (nrow(site_correlations) > 0) {
    site_correlations |>
      dplyr::filter(!is.na(.data$r)) |>
      dplyr::group_by(.data$climate_variable) |>
      dplyr::summarise(n_cells = dplyr::n(),
                       median_r = stats::median(.data$r),
                       q25_r = stats::quantile(.data$r, 0.25),
                       q75_r = stats::quantile(.data$r, 0.75),
                       share_negative = mean(.data$r < 0),
                       .groups = "drop")
  } else {
    tibble::tibble()
  }
  
  # --- Which cells and periods each side covers ---------------------------
  # Two independent bounds decide estimability. A per-cell series cannot be
  # longer than the number of periods the vector survey used anywhere, whatever
  # the climate coverage is; and it cannot outlast the climate series on that
  # cell. Naming both stops a coverage statement from implying that fixing
  # coverage would make the estimate possible.
  n_vector_cells   <- if (per_site)
    dplyr::n_distinct(vec_agg$grid_location_id) else NA_integer_
  n_climate_cells  <- if (per_site)
    dplyr::n_distinct(environment_cells$location_id) else NA_integer_
  n_joined_cells   <- if (per_site) n_units else NA_integer_
  n_vector_periods <- dplyr::n_distinct(vec_agg$date)
  
  temporal_bound <- n_vector_periods < min_n
  coverage_bound <- per_site && n_joined_cells < n_vector_cells
  
  insufficient <- n_pairs < min_n || temporal_bound ||
    (per_site && n_joined_cells == 0)
  
  reason <- if (!insufficient) {
    NA_character_
  } else if (temporal_bound) {
    paste0(
      "The vector survey yields ", n_vector_periods, " distinct sampling ",
      "period(s) over ", nrow(vectors), " observation(s), so no grid cell can ",
      "accumulate more than ", n_vector_periods, " paired month(s) against a ",
      "threshold of ", min_n, ". ",
      if (coverage_bound) paste0(
        "Coverage compounds this: climate reaches ", n_climate_cells, " of ",
        "the ", n_vector_cells, " cell(s) the sampled sites pair to, leaving ",
        n_joined_cells, " cell(s) carrying both and ", n_pairs, " paired ",
        "site-month(s). ")
      else "",
      "Reaching the threshold would require extending the sampling series, ",
      "not the climate surface: ", n_vector_periods, " paired observation(s) ",
      "cannot separate climate from season at any aggregation."
    )
  } else if (coverage_bound) {
    paste0(
      "Climate covers ", n_climate_cells, " grid cell(s) while the sampled ",
      "sites pair to ", n_vector_cells, "; only ", n_joined_cells,
      " cell(s) carry both, giving ", n_pairs, " paired site-month(s) against ",
      "a threshold of ", min_n, ". The binding constraint here is the spatial ",
      "coverage of fact_environment."
    )
  } else {
    paste0(
      "Pooled mode: ", n_pairs, " period(s) of a spatial mean over ",
      dplyr::n_distinct(n_climate_cells), " cell(s). Vector observations ",
      "pooled across locations share no spatial support with a mean over the ",
      "grid, so r describes the study area's shape, not a response."
    )
  }
  
  if (per_site && !insufficient &&
      (nrow(site_summary) == 0 || max(site_summary$n_cells) < min_sites)) {
    insufficient <- TRUE
    reason <- paste0(
      n_pairs, " paired site-month(s) across ", n_joined_cells, " grid cell(s), ",
      "but ",
      if (nrow(site_summary) == 0) "no cell"
      else paste0("only ", max(site_summary$n_cells), " cell(s)"),
      " reached ", min_n, " paired months. ", min_sites,
      " cell(s) are required before a per-site coefficient is reported."
    )
  }
  
  # --- Pooled estimate, labelled by support -------------------------------
  overall <- estimate_unit(merged)
  if (insufficient) {
    overall$correlations <- dplyr::mutate(
      overall$correlations, r = NA_real_, p = NA_real_, p_naive = NA_real_,
      ci_lower = NA_real_, ci_upper = NA_real_)
    overall$lag_correlations <- dplyr::mutate(
      overall$lag_correlations, r = NA_real_, p = NA_real_,
      p_naive = NA_real_, ci_lower = NA_real_, ci_upper = NA_real_)
    overall$optimal_lags <- tibble::tibble()
  }
  
  if (fdr_correct) {
    overall$correlations     <- .adjust_p(overall$correlations)
    overall$lag_correlations <- .adjust_p(overall$lag_correlations)
  }
  
  seasonal <- .seasonal_pattern(merged, climate_variables)
  envelope <- purrr::map(climate_variables, function(v)
    .climate_envelope(merged, v)) |> purrr::list_rbind()
  
  # --- Per-group, pooled-support estimation -------------------------------
  by_group_cor <- tibble::tibble()
  if (length(group_cols) > 0) {
    by_group_cor <- merged |>
      dplyr::group_by(dplyr::across(dplyr::all_of(group_cols))) |>
      dplyr::group_split() |>
      purrr::map(function(frame) {
        est <- estimate_unit(frame)
        if (nrow(est$correlations) == 0) return(tibble::tibble())
        key <- frame[1, group_cols, drop = FALSE]
        dplyr::bind_cols(key[rep(1, nrow(est$correlations)), , drop = FALSE],
                         est$correlations)
      }) |>
      purrr::list_rbind()
  }
  
  list(
    error                 = NULL,
    support               = if (per_site) "per_site" else "pooled_spatial_mean",
    insufficient          = insufficient,
    insufficient_reason   = reason,
    temporal_bound        = temporal_bound,
    coverage_bound        = coverage_bound,
    aggregation           = aggregation,
    vector_col            = vector_col,
    climate_variables     = climate_variables,
    group_cols            = group_cols,
    merged_data           = merged,
    correlations          = overall$correlations,
    lag_correlations      = overall$lag_correlations,
    optimal_lags          = overall$optimal_lags,
    site_correlations     = site_correlations,
    site_summary          = site_summary,
    seasonal              = seasonal,
    envelope              = envelope,
    by_group_correlations = by_group_cor,
    summary = list(
      total_observations = n_pairs,
      date_range         = range(merged$date, na.rm = TRUE),
      mean_vector        = mean(merged$value, na.rm = TRUE),
      max_vector         = max(merged$value, na.rm = TRUE),
      aggregation        = aggregation,
      vector_col         = vector_col,
      climate_variables  = climate_variables,
      n_groups           = if (length(group_cols))
        dplyr::n_distinct(merged[group_cols]) else 1L,
      n_spatial_units    = n_units,
      n_vector_cells     = n_vector_cells,
      n_climate_cells    = n_climate_cells,
      n_joined_cells     = n_joined_cells,
      n_vector_periods   = n_vector_periods,
      temporal_bound     = temporal_bound,
      coverage_bound     = coverage_bound,
      support            = if (per_site) "per_site" else "pooled_spatial_mean",
      min_n              = min_n,
      min_sites          = min_sites,
      p_value_basis      = "Bartlett effective n"
    )
  )
}

# ---------------------------------------------------------------------------
# Public: plot_vector_climate
# ---------------------------------------------------------------------------

#' Format a p-value for annotation
#' @noRd
.fmt_p <- function(p) {
  if (length(p) == 0 || is.na(p)) return("p = NA")
  if (p < 0.001) return("p < 0.001")
  glue::glue("p = {formatC(p, digits = 3, format = 'f')}")
}

#' Significance stars
#' @noRd
.stars <- function(p) {
  ifelse(is.na(p), "",
         ifelse(p < 0.001, "***",
                ifelse(p < 0.01, "**",
                       ifelse(p < 0.05, "*", "ns"))))
}

#' The p-value column to annotate with: adjusted when present
#' @noRd
.p_col <- function(tbl) if ("p_adj" %in% names(tbl)) "p_adj" else "p"

#' Plot the four-panel figure for one climate variable
#' @noRd
.plot_one_variable <- function(result, var, study_name, out_dir) {
  merged <- result$merged_data
  pcol   <- .p_col(result$correlations)
  
  ct <- result$correlations |> dplyr::filter(.data$climate_variable == var)
  ann <- if (nrow(ct) == 1L && !is.na(ct$r)) {
    glue::glue("r = {formatC(ct$r, digits = 2, format = 'f')}, ",
               "{.fmt_p(ct[[pcol]])}, n = {ct$n}, ",
               "n_eff = {formatC(ct$n_effective, digits = 1, format = 'f')}")
  } else {
    "r = NA"
  }
  
  support_label <- if (identical(result$support, "per_site"))
    "per grid cell" else "pooled spatial mean"
  
  pA <- ggplot2::ggplot(merged, ggplot2::aes(x = .data[[var]],
                                             y = .data$value)) +
    ggplot2::geom_point(alpha = 0.5, color = "#3B82F6", size = 1.4) +
    ggplot2::geom_smooth(method = "loess", formula = y ~ x, se = TRUE,
                         color = "#1E40AF", fill = "#93C5FD",
                         linewidth = 0.8) +
    ggplot2::labs(x = var, y = "Vector abundance", title = "Association",
                  subtitle = paste0(ann, "  (", support_label, ")")) +
    theme_cdm()
  
  lags <- result$lag_correlations |>
    dplyr::filter(.data$climate_variable == var)
  pB <- if (.has_col(lags, "r") && any(!is.na(lags$r))) {
    ggplot2::ggplot(lags, ggplot2::aes(x = .data$lag, y = .data$r)) +
      ggplot2::geom_hline(yintercept = 0, linetype = "dashed",
                          color = "grey50") +
      ggplot2::geom_ribbon(ggplot2::aes(ymin = .data$ci_lower,
                                        ymax = .data$ci_upper),
                           fill = "#93C5FD", alpha = 0.4) +
      ggplot2::geom_line(color = "#1E40AF", linewidth = 0.8) +
      ggplot2::geom_point(color = "#1E40AF", size = 2) +
      ggplot2::labs(x = "Lag (months)", y = "Correlation (r)",
                    title = "Lag correlation",
                    subtitle = "95% CI on the Bartlett effective n") +
      theme_cdm()
  } else {
    ggplot2::ggplot() + ggplot2::theme_void() +
      ggplot2::labs(title = "No lag data")
  }
  
  env <- if (.has_col(result$envelope, "variable"))
    dplyr::filter(result$envelope, .data$variable == var)
  else tibble::tibble()
  pC <- if (nrow(env) > 0) {
    ggplot2::ggplot(env, ggplot2::aes(x = .data$bin_center, y = .data$mean)) +
      ggplot2::geom_ribbon(ggplot2::aes(ymin = .data$mean - .data$sd,
                                        ymax = .data$mean + .data$sd),
                           fill = "#93C5FD", alpha = 0.4) +
      ggplot2::geom_line(color = "#1E40AF", linewidth = 0.8) +
      ggplot2::geom_point(color = "#1E40AF", size = 2) +
      ggplot2::labs(x = var, y = "Vector abundance",
                    title = "Climate envelope",
                    subtitle = "Deciles of the exposure, mean \u00b1 1 SD") +
      theme_cdm()
  } else {
    ggplot2::ggplot() + ggplot2::theme_void() +
      ggplot2::labs(title = "No envelope data")
  }
  
  sea <- result$seasonal |>
    dplyr::filter(.data$variable %in% c("vector", var))
  pD <- if (nrow(sea) > 0) {
    ggplot2::ggplot(sea, ggplot2::aes(x = .data$month, y = .data$value_norm,
                                      color = .data$variable)) +
      ggplot2::geom_line(linewidth = 0.9) +
      ggplot2::geom_point(size = 2) +
      ggplot2::scale_color_manual(
        values = c("vector" = "#EF4444", stats::setNames("#3B82F6", var)),
        labels = c("vector" = "Vector", stats::setNames(var, var))
      ) +
      ggplot2::scale_x_continuous(breaks = 1:12, labels = month.abb) +
      ggplot2::labs(x = NULL, y = "Normalised (0-1)", color = NULL,
                    title = "Seasonal pattern") +
      theme_cdm()
  } else {
    ggplot2::ggplot() + ggplot2::theme_void() +
      ggplot2::labs(title = "No seasonal data")
  }
  
  combined <- patchwork::wrap_plots(pA, pB, pC, pD, ncol = 2) +
    patchwork::plot_annotation(
      title = glue::glue("Vector vs {var}: {study_name}"),
      theme = ggplot2::theme(
        plot.title = ggplot2::element_text(face = "bold", size = 14)
      )
    )
  
  path <- file.path(out_dir,
                    glue::glue("{study_name}_vector_climate_{var}.png"))
  ggplot2::ggsave(path, combined, width = 12, height = 10, dpi = 300,
                  bg = "white")
  path
}

#' Plot the distribution of per-cell correlations
#' @noRd
.plot_site_distribution <- function(result, study_name, out_dir) {
  sc <- result$site_correlations
  if (!.has_col(sc, "r") || nrow(sc) == 0 || all(is.na(sc$r))) return(NULL)
  
  sc <- sc |> dplyr::filter(!is.na(.data$r))
  ss <- result$site_summary
  
  p <- ggplot2::ggplot(sc, ggplot2::aes(x = .data$r)) +
    ggplot2::geom_histogram(bins = 20, fill = "#3B82F6", alpha = 0.8,
                            color = "white") +
    ggplot2::geom_vline(xintercept = 0, linetype = "dashed",
                        color = "grey40") +
    ggplot2::geom_vline(data = ss, color = "#EF4444", linewidth = 0.8,
                        ggplot2::aes(xintercept = .data$median_r)) +
    ggplot2::facet_wrap(~ climate_variable, scales = "free_y") +
    ggplot2::labs(
      x = "Correlation (r) within one grid cell", y = "Grid cells",
      title = glue::glue("Per-cell vector-climate correlations: {study_name}"),
      subtitle = glue::glue(
        "Red line = median. ", nrow(sc), " cell-variable estimate(s) over ",
        dplyr::n_distinct(sc$grid_location_id), " cell(s); min_n = ",
        result$summary$min_n, " paired months."
      )
    ) +
    theme_cdm()
  
  path <- file.path(out_dir,
                    glue::glue("{study_name}_vector_climate_sites.png"))
  ggplot2::ggsave(path, p, width = 10, height = 4.5, dpi = 300, bg = "white")
  path
}

#' Pooled correlation bar chart
#' @noRd
.plot_correlation_summary <- function(result, study_name, out_dir) {
  if (nrow(result$correlations) == 0) return(NULL)
  pcol <- .p_col(result$correlations)
  
  cors_df <- result$correlations |>
    dplyr::mutate(
      climate_variable = stats::reorder(.data$climate_variable, .data$r),
      stars = .stars(.data[[pcol]])
    )
  
  p <- ggplot2::ggplot(cors_df, ggplot2::aes(x = .data$climate_variable,
                                             y = .data$r,
                                             fill = .data$r > 0)) +
    ggplot2::geom_col(alpha = 0.85, width = 0.7) +
    ggplot2::geom_text(ggplot2::aes(label = .data$stars),
                       hjust = ifelse(cors_df$r > 0, -0.3, 1.3),
                       color = "grey20", size = 3.5) +
    ggplot2::geom_hline(yintercept = 0, color = "grey40") +
    ggplot2::scale_fill_manual(values = c(`TRUE` = "#3B82F6",
                                          `FALSE` = "#EF4444"),
                               guide = "none") +
    ggplot2::coord_flip() +
    ggplot2::labs(
      title = glue::glue("Vector-climate correlations: {study_name}"),
      subtitle = paste0("Pearson r, ", result$summary$p_value_basis,
                        ".  * p<0.05,  ** p<0.01,  *** p<0.001"),
      x = NULL, y = "Correlation (r)",
      caption = glue::glue("{nrow(result$merged_data)} paired period(s); ",
                           "support = ", result$support)
    ) +
    theme_cdm()
  
  path <- file.path(out_dir,
                    glue::glue("{study_name}_vector_climate_correlations.png"))
  ggplot2::ggsave(path, p, width = 8, height = 4, dpi = 300, bg = "white")
  path
}

#' Plot vector-climate results
#'
#' Writes a correlation summary, one four-panel figure per climate variable,
#' and a per-cell distribution when cell replicates exist. Pooled figures are
#' suppressed when the analysis reports no estimable association.
#'
#' @param result      Output of `analyze_vector_climate()`.
#' @param study_name  Study name used in file names and titles.
#' @param out_dir     Directory for PNG files.
#' @return Character vector of file paths (invisibly).
#' @export
plot_vector_climate <- function(result, study_name, out_dir) {
  if (!is.null(result$error)) {
    warning("Skipping vector-climate plot: ", result$error)
    return(invisible(character()))
  }
  fs::dir_create(out_dir)
  paths <- character()
  
  # A coefficient the analysis refused is not a coefficient to draw. The
  # reason is emitted, so an empty figure cannot be read as a null result.
  if (isTRUE(result$insufficient)) {
    cli::cli_warn(c(
      "Pooled vector-climate figures suppressed: no estimable association.",
      "i" = result$insufficient_reason
    ))
  } else {
    f_cor <- tryCatch(.plot_correlation_summary(result, study_name, out_dir),
                      error = function(e) {
                        warning("Could not plot correlation summary: ",
                                conditionMessage(e))
                        NULL
                      })
    if (!is.null(f_cor)) paths <- c(paths, f_cor)
    
    for (var in result$climate_variables) {
      p <- tryCatch(
        .plot_one_variable(result, var, study_name, out_dir),
        error = function(e) {
          warning("Could not plot variable ", var, ": ", conditionMessage(e))
          NULL
        }
      )
      if (!is.null(p)) paths <- c(paths, p)
    }
  }
  
  f_sites <- tryCatch(
    .plot_site_distribution(result, study_name, out_dir),
    error = function(e) {
      warning("Could not plot per-cell distribution: ", conditionMessage(e))
      NULL
    }
  )
  if (!is.null(f_sites)) paths <- c(paths, f_sites)
  
  if (length(paths) == 0) {
    cli::cli_inform(c(
      "!" = "No vector-climate figure was written.",
      "i" = "No estimable coefficient and no cell replicate: the study area ",
      "holds too few paired months."
    ))
  }
  
  invisible(paths)
}