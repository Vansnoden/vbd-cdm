# R/analysis_vector_burden.R
#
# Vector abundance against modelled disease burden at grid-cell level.
#
# Burden is annual and modelled; vectors are occasional collections. The only
# shared unit is the cell-year. The primary estimator is a within-year rank
# correlation across cells, because each cell contributes once per year and
# that estimate carries no repeated-measures inflation. The pooled cell-year
# correlation is reported beside it, labelled, because better-sampled sites
# appear in several years.

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

#' Spearman correlation with a p-value, refusing degenerate input
#' @noRd
.spearman <- function(x, y, min_n = 5L) {
  null <- list(rho = NA_real_, p = NA_real_, n = 0L)
  if (length(x) != length(y) || length(x) == 0) return(null)
  ok <- stats::complete.cases(x, y)
  n  <- sum(ok)
  null$n <- as.integer(n)
  if (n < max(3L, min_n)) return(null)
  x_ok <- x[ok]
  y_ok <- y[ok]
  if (stats::sd(x_ok) == 0 || stats::sd(y_ok) == 0) return(null)
  ct <- tryCatch(
    stats::cor.test(x_ok, y_ok, method = "spearman", exact = FALSE),
    error = function(e) NULL
  )
  if (is.null(ct)) return(null)
  list(rho = unname(ct$estimate), p = ct$p.value, n = as.integer(n))
}

#' Auto-detect the vector abundance column
#' @noRd
.vb_vector_col <- function(df, preferred = c("count", "density_per_trap")) {
  for (col in preferred) if (col %in% names(df)) return(col)
  cli::cli_abort("No vector abundance column found in {.val {names(df)}}.")
}

# ---------------------------------------------------------------------------
# Public: panel construction
# ---------------------------------------------------------------------------

#' Build the cell-year panel shared by vectors and modelled burden
#'
#' Abundance is averaged over collections rather than summed, so a cell with
#' twelve trap nights is not ranked above one with two for effort alone.
#'
#' @param vectors     Output of query_vectors(); must carry location_id, date.
#' @param site_grid   Output of assign_site_grid().
#' @param burden      Output of query_burden(); must carry location_id, year.
#' @param vector_col  Abundance column; auto-detected when NULL.
#' @return A list with `panel`, `coverage` and `error`.
#' @export
build_vector_burden_panel <- function(vectors, site_grid, burden,
                                      vector_col = NULL) {
  if (is.null(vectors) || nrow(vectors) == 0)
    return(list(error = "No vector data available."))
  if (is.null(site_grid) || nrow(site_grid) == 0)
    return(list(error = "No site to grid-cell pairing available."))
  if (is.null(burden) || nrow(burden) == 0)
    return(list(error = "No modelled burden available."))
  
  if (is.null(vector_col)) vector_col <- .vb_vector_col(vectors)
  if (!vector_col %in% names(vectors))
    return(list(error = glue::glue("Vector column '{vector_col}' not found.")))
  if (!all(c("location_id", "year", "cases_mean") %in% names(burden)))
    return(list(error = "burden must carry location_id, year and cases_mean."))
  
  # One burden row per cell-year is expected; averaging rather than taking the
  # first row keeps the panel correct if a second disease ever appears.
  bu <- burden |>
    dplyr::group_by(.data$location_id, .data$year) |>
    dplyr::summarise(cases_mean = mean(.data$cases_mean, na.rm = TRUE),
                     .groups = "drop")
  
  vec <- vectors |>
    dplyr::mutate(date = as.Date(.data$date),
                  year = as.integer(lubridate::year(.data$date))) |>
    dplyr::inner_join(
      dplyr::select(site_grid, "location_id", "grid_location_id"),
      by = "location_id", relationship = "many-to-many"
    ) |>
    dplyr::group_by(.data$grid_location_id, .data$year) |>
    dplyr::summarise(
      n_collections = dplyr::n(),
      n_sites       = dplyr::n_distinct(.data$location_id),
      n_dates       = dplyr::n_distinct(.data$date),
      n_species     = dplyr::n_distinct(.data$species_name),
      abundance     = mean(.data[[vector_col]], na.rm = TRUE),
      total_count   = sum(.data[[vector_col]], na.rm = TRUE),
      .groups       = "drop"
    ) |>
    dplyr::rename(location_id = "grid_location_id")
  
  panel <- dplyr::inner_join(vec, bu, by = c("location_id", "year")) |>
    dplyr::arrange(.data$year, .data$location_id)
  
  coverage <- tibble::tibble(
    measure = c("cells with vector observations",
                "cells with modelled burden",
                "cells with both",
                "cells with vectors but no burden"),
    cells = c(
      dplyr::n_distinct(vec$location_id),
      dplyr::n_distinct(bu$location_id),
      dplyr::n_distinct(panel$location_id),
      length(setdiff(unique(vec$location_id), unique(bu$location_id)))
    )
  )
  
  list(error = NULL, panel = panel, coverage = coverage,
       vector_col = vector_col)
}

# ---------------------------------------------------------------------------
# Public: analysis
# ---------------------------------------------------------------------------

#' Vector abundance against modelled burden
#'
#' @param vectors    Output of query_vectors().
#' @param site_grid  Output of assign_site_grid().
#' @param burden     Output of query_burden().
#' @param vector_col Abundance column; auto-detected when NULL.
#' @param min_cells  Minimum cells in a year before that year is reported.
#' @return A list; see `summary` for the support and the verdict.
#' @export
analyze_vector_burden <- function(vectors, site_grid, burden,
                                  vector_col = NULL, min_cells = 5L) {
  built <- build_vector_burden_panel(vectors, site_grid, burden, vector_col)
  if (!is.null(built$error)) return(list(error = built$error))
  
  panel <- built$panel
  min_cells <- as.integer(min_cells)
  
  if (nrow(panel) == 0) {
    return(list(
      error = paste0(
        "The vector and burden streams do not intersect at cell-year level: ",
        "no grid cell carries both a vector collection and a modelled burden ",
        "value in the same year."),
      coverage = built$coverage))
  }
  
  # Pooled across every cell-year. Cells with several sampling years enter
  # more than once, so this is descriptive rather than an independent-sample
  # estimate and is labelled as such wherever it is reported.
  pooled <- .spearman(panel$abundance, panel$cases_mean, min_cells)
  
  # Within-year cross-section: each cell appears once per year, so no
  # repeated-measures inflation. This is the estimate to quote.
  by_year <- panel |>
    dplyr::group_by(.data$year) |>
    dplyr::group_split() |>
    purrr::map(function(frame) {
      res <- .spearman(frame$abundance, frame$cases_mean, min_cells)
      tibble::tibble(
        year       = as.integer(dplyr::first(frame$year)),
        cells      = dplyr::n_distinct(frame$location_id),
        rho        = res$rho,
        p          = res$p,
        n_used     = res$n,
        reportable = !is.na(res$rho) && nrow(frame) >= min_cells
      )
    }) |>
    purrr::list_rbind()
  
  reportable <- by_year |> dplyr::filter(.data$reportable)
  
  sufficient <- nrow(reportable) > 0
  
  reason <- if (sufficient) {
    NA_character_
  } else {
    paste0(
      "No year reached ", min_cells, " grid cells carrying both a vector ",
      "collection and a modelled burden value; the largest year holds ",
      if (nrow(by_year) == 0) 0L else max(by_year$cells), ". ",
      "The panel holds ", nrow(panel), " cell-year(s) across ",
      dplyr::n_distinct(panel$location_id), " cell(s) and ",
      dplyr::n_distinct(panel$year), " year(s), which is too thin for a ",
      "within-year rank correlation across cells."
    )
  }
  
  list(
    error      = NULL,
    sufficient = sufficient,
    reason     = reason,
    coverage   = built$coverage,
    panel      = panel,
    pooled     = pooled,
    by_year    = by_year,
    vector_col = built$vector_col,
    summary = list(
      panel_rows       = nrow(panel),
      n_cells          = dplyr::n_distinct(panel$location_id),
      n_years          = dplyr::n_distinct(panel$year),
      years            = paste(sort(unique(panel$year)), collapse = ", "),
      min_cells        = min_cells,
      reportable_years = nrow(reportable),
      pooled_rho       = pooled$rho,
      pooled_p         = pooled$p,
      pooled_n         = pooled$n,
      abundance_basis  = paste0("mean ", built$vector_col,
                                " per collection, all anopheline species"),
      design           = "cell-year; within-year cross-section primary"
    )
  )
}

# ---------------------------------------------------------------------------
# Public: plot
# ---------------------------------------------------------------------------

#' Plot vector abundance against modelled burden
#'
#' Two panels: the cell-year scatter by year, and the within-year rank
#' correlation with its cell count. A year without enough cells is drawn as a
#' gap, not as a zero.
#'
#' @param result     Output of `analyze_vector_burden()`.
#' @param study_name Study name used in file names and titles.
#' @param out_dir    Directory for PNG files.
#' @return The file path, invisibly.
#' @export
plot_vector_burden <- function(result, study_name, out_dir) {
  if (!is.null(result$error)) {
    warning("Skipping vector-burden plot: ", result$error)
    return(invisible(character()))
  }
  fs::dir_create(out_dir)
  
  panel <- result$panel
  
  # Burden spans zero to tens of thousands, and 847 cell-years are exactly
  # zero. A plain log scale would drop them and leave the impression that no
  # cell went without transmission.
  pA <- ggplot2::ggplot(panel,
                        ggplot2::aes(x = .data$abundance,
                                     y = .data$cases_mean)) +
    ggplot2::geom_point(alpha = 0.65, color = "#3B82F6", size = 1.8) +
    ggplot2::facet_wrap(~ year, scales = "free") +
    ggplot2::scale_y_continuous(
      trans = scales::pseudo_log_trans(base = 10)
    ) +
    ggplot2::labs(
      x = glue::glue("Vector abundance ({result$summary$abundance_basis})"),
      y = "Modelled cases (pseudo-log)",
      title = "Vector abundance against modelled burden",
      subtitle = glue::glue(
        "{result$summary$panel_rows} cell-year(s), ",
        "{result$summary$n_cells} cell(s), ",
        "{result$summary$n_years} year(s)"
      )
    ) +
    theme_cdm()
  
  by_year <- result$by_year
  pB <- if (nrow(by_year) > 0) {
    ggplot2::ggplot(by_year,
                    ggplot2::aes(x = factor(.data$year), y = .data$rho)) +
      ggplot2::geom_hline(yintercept = 0, linetype = "dashed",
                          color = "grey50") +
      ggplot2::geom_col(fill = "#1E40AF", alpha = 0.85, na.rm = TRUE) +
      ggplot2::geom_text(ggplot2::aes(label = .data$cells),
                         vjust = -0.4, size = 3, color = "grey30",
                         na.rm = TRUE) +
      ggplot2::labs(
        x = NULL, y = "Spearman rho",
        title = "Within-year rank correlation",
        subtitle = "Numbers above bars are cells available in that year"
      ) +
      theme_cdm()
  } else {
    ggplot2::ggplot() + ggplot2::theme_void() +
      ggplot2::labs(title = "No within-year estimate available")
  }
  
  combined <- patchwork::wrap_plots(pA, pB, ncol = 2) +
    patchwork::plot_annotation(
      title = glue::glue("Vector abundance and modelled burden: {study_name}"),
      subtitle = paste0(
        "Descriptive association over cell-years. Burden is a modelled ",
        "surface, so rho does not identify a transmission effect."),
      theme = ggplot2::theme(
        plot.title = ggplot2::element_text(face = "bold", size = 14),
        plot.subtitle = ggplot2::element_text(color = "grey40")
      )
    )
  
  path <- file.path(out_dir, glue::glue("{study_name}_vector_burden.png"))
  ggplot2::ggsave(path, combined, width = 12, height = 5.5,
                  dpi = 300, bg = "white")
  invisible(path)
}