# R/qa.R
#
# Data QA: what is actually available for this study?
# Returns a plain list of small tibbles.
#
# Missing date strings are "" rather than NA, because NA_character_ cannot
# survive Quarto's YAML 1.2 parameter serialisation.

#' Summarize availability across the core data sources
#'
#' @param cases          Output of `query_cases()`.
#' @param vectors        Output of `query_vectors()`.
#' @param environment    Output of `query_environment()`.
#' @param locations      Output of `resolve_location_ids()`.
#' @param cfg            Analysis config.
#' @param grid_locations Output of `resolve_grid_location_ids()`.
#' @param site_grid      Output of `summarise_site_grid()`, or NULL.
#' @return A named list of tibbles.
#' @export
summarize_available_data <- function(cases, vectors, environment,
                                     locations, cfg,
                                     grid_locations = NULL,
                                     site_grid = NULL) {
  .emptydate <- function(x) {
    if (is.null(x) || length(x) == 0 || is.na(x)) "" else as.character(x)
  }
  
  tbl <- function(name, df) {
    has_date <- "date" %in% names(df) && nrow(df) > 0
    tibble::tibble(
      dataset   = name,
      n_records = nrow(df),
      date_min  = if (has_date) .emptydate(min(df$date, na.rm = TRUE)) else "",
      date_max  = if (has_date) .emptydate(max(df$date, na.rm = TRUE)) else ""
    )
  }
  
  tables <- dplyr::bind_rows(
    tibble::tibble(dataset = "locations", n_records = nrow(locations),
                   date_min = "", date_max = ""),
    tbl("cases",       cases),
    tbl("vectors",     vectors),
    tbl("environment", environment)
  )
  
  # Two questions, two tables. A tier alone does not say whether a row is a
  # unit, a pixel or a sampling place, so both are reported.
  locations_by_class <- if (nrow(locations) > 0 &&
                            "location_class" %in% names(locations)) {
    locations |>
      dplyr::count(.data$location_class, .data$admin_level,
                   name = "n_locations", sort = TRUE)
  } else {
    tibble::tibble(location_class = character(), admin_level = character(),
                   n_locations = integer())
  }
  
  grid_scope <- tibble::tibble(
    measure = c("grid cells in scope",
                "grid cells with a containing tier",
                "grid cells with no tier"),
    n = c(
      if (is.null(grid_locations)) 0L else nrow(grid_locations),
      if (is.null(grid_locations) || nrow(grid_locations) == 0) 0L
      else sum(!is.na(grid_locations$admin_level)),
      if (is.null(grid_locations) || nrow(grid_locations) == 0) 0L
      else sum(is.na(grid_locations$admin_level))
    )
  )
  
  # The per-site join is only credible if the distances are small and the
  # unpaired count is known, so both are reported rather than assumed.
  site_pairing <- if (is.null(site_grid) || nrow(site_grid) == 0) {
    tibble::tibble(measure = c("sites paired", "distinct grid cells",
                               "median distance (km)", "max distance (km)"),
                   value = c(0, 0, NA_real_, NA_real_))
  } else {
    tibble::tibble(
      measure = c("sites paired", "distinct grid cells",
                  "median distance (km)", "max distance (km)"),
      value = c(site_grid$sites_paired, site_grid$distinct_cells,
                site_grid$median_distance_km, site_grid$max_distance_km)
    )
  }
  
  species <- if ("species_name" %in% names(vectors) && nrow(vectors) > 0) {
    vectors |>
      dplyr::filter(!is.na(.data$species_name), .data$species_name != "") |>
      dplyr::count(.data$species_name, name = "n_records", sort = TRUE)
  } else {
    tibble::tibble(species_name = character(), n_records = integer())
  }
  
  env_vars <- if (nrow(environment) > 0) {
    vars <- setdiff(names(environment), c("date", "year", "month", "period"))
    vars <- vars[vapply(environment[vars], is.numeric, logical(1))]
    tibble::tibble(
      variable = vars,
      n_values = vapply(vars, function(v) sum(!is.na(environment[[v]])),
                        integer(1))
    )
  } else {
    tibble::tibble(variable = character(), n_values = integer())
  }
  
  monthly_cases <- if (nrow(cases) > 0) {
    cases |>
      dplyr::mutate(month_start = lubridate::floor_date(.data$date, "month")) |>
      dplyr::group_by(.data$month_start) |>
      dplyr::summarise(case_count = sum(.data$case_count, na.rm = TRUE),
                       .groups = "drop") |>
      dplyr::arrange(.data$month_start)
  } else {
    tibble::tibble(month_start = as.Date(character()), case_count = numeric())
  }
  
  list(
    config             = cfg,
    tables             = tables,
    locations_by_class = locations_by_class,
    grid_scope         = grid_scope,
    site_pairing       = site_pairing,
    species            = species,
    environment_vars   = env_vars,
    monthly_cases      = monthly_cases
  )
}