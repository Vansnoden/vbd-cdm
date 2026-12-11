# R/db_queries.R
#
# All SQL lives here. Each function returns a tibble. Nothing in this file
# knows about analysis.
#
# Two location columns, two questions:
#
#   location_class  what a row is: boundary, grid, site or occurrence
#   admin_level     the tier that contains it: admin0..admin3, or NULL
#
# A grid cell is therefore location_class = 'grid' with admin_level = 'admin3'
# when a ward contains it. Any query that asks admin_level for a class gets an
# answer that is silently wrong, which is why neither column is compared to the
# other's vocabulary anywhere in this file.
#
# Scope resolution is one downward walk:
#
#   resolve_location_ids()       the boundary units, sites and occurrences
#   resolve_grid_location_ids()  the grid cells
#
# Both share .resolve_scope(), so the two can never disagree about what is in
# the study area. parent_location_id means "contained by": A9b parents a place
# to the unit that holds it, so a walk from a county reaches its wards, the
# sites inside those wards, and the grid cells over them.

# ---------------------------------------------------------------------------
# Location resolution
# ---------------------------------------------------------------------------

# A row is a raster pixel. Excluded from fact-oriented scope, selected by
# resolve_grid_location_ids().
.NOT_GRID <- "COALESCE(l.location_class, '') <> 'grid'"

.GRID_ONLY <- "COALESCE(l.location_class, '') = 'grid'"

#' Resolve the study-area locations a fact row can point at.
#'
#' Returns boundary units, sites and occurrences. Grid cells are excluded: no
#' vector, case or resistance row ever points at one, and a substring filter
#' like "Siaya" would otherwise drag in every pixel whose containing unit is
#' Siaya.
#'
#' @param countries   ISO alpha-2 codes, or NULL.
#' @param locations   Location names, matched exactly or as substrings, or NULL.
#' @param admin_level Tier to match names at: admin0..admin3, or NULL for any.
#' @param db_path     Optional SQLite path.
#' @param db_url      Optional full connection URL.
#' @param descendants Expand each matched unit to its subtree. Default TRUE.
#' @return Tibble: location_id, name, country_code, admin_level,
#'   location_class.
#' @export
resolve_location_ids <- function(countries = NULL, locations = NULL,
                                 admin_level = NULL, db_path = NULL,
                                 db_url = NULL, descendants = TRUE) {
  scope <- .resolve_scope(countries, locations, admin_level, db_path, db_url,
                          descendants = descendants)
  
  out <- scope[scope$location_class != "grid", , drop = FALSE]
  
  if (nrow(out) == 0) {
    cli::cli_abort(c(
      "No administrative location matched the configured filter.",
      "i" = paste0("countries = ", .fmt_vals(normalize_all_list(countries))),
      "i" = paste0("locations = ", .fmt_vals(normalize_all_list(locations))),
      "i" = paste0("admin_level = ", admin_level %||% "(any)"),
      "i" = paste0("The subtree holds ", nrow(scope), " row(s), all of class ",
                   "'grid'."),
      "i" = paste0("Check: SELECT admin_level, location_class, COUNT(*) ",
                   "FROM dim_location GROUP BY 1, 2;")
    ))
  }
  out
}

#' Resolve the grid cells under the study area.
#'
#' The environment query's location set. A grid cell belongs to the study area
#' when its parent chain reaches a unit the config names, and by no other
#' definition: proximity is not recomputed here, so a cell that Python
#' consolidation left unparented is reported rather than guessed at.
#'
#' @inheritParams resolve_location_ids
#' @return Tibble: location_id, name, country_code, admin_level,
#'   location_class.
#' @export
resolve_grid_location_ids <- function(countries = NULL, locations = NULL,
                                      admin_level = NULL, db_path = NULL,
                                      db_url = NULL) {
  scope <- .resolve_scope(countries, locations, admin_level, db_path, db_url,
                          descendants = TRUE)
  
  grid <- scope[scope$location_class == "grid", , drop = FALSE]
  
  if (nrow(grid) > 0) {
    cli::cli_inform(c(
      "v" = paste0("Study area: ", nrow(scope) - nrow(grid), " location row(s) ",
                   "and ", nrow(grid), " grid cell(s), reached through ",
                   "parent_location_id.")
    ))
    return(grid)
  }
  
  n_grid <- .scalar_count(
    "SELECT COUNT(*) AS n FROM dim_location l WHERE location_class = 'grid'",
    db_path, db_url)
  n_orphan <- .scalar_count(
    paste0("SELECT COUNT(*) AS n FROM dim_location l ",
           "WHERE location_class = 'grid' AND parent_location_id IS NULL"),
    db_path, db_url)
  n_unrooted <- .scalar_count(paste0(
    "SELECT COUNT(*) AS n FROM dim_location l WHERE location_class = 'grid' ",
    "AND l.parent_location_id IS NOT NULL AND NOT EXISTS (",
    "  SELECT 1 FROM dim_location p WHERE p.location_id = l.parent_location_id)"),
    db_path, db_url)
  
  cause <- if (n_grid == 0) {
    paste0(
      "dim_location holds no location_class = 'grid' row. MAP and ERA5 have ",
      "not been ingested, or the class pass mislabelled them: run ",
      "`SELECT location_class, COUNT(*) FROM dim_location GROUP BY 1;`."
    )
  } else if (n_orphan > 0) {
    paste0(
      n_orphan, " of ", n_grid, " grid cell(s) have parent_location_id = NULL. ",
      "Python consolidation assigns that parent ",
      "(DataConsolidator._assign_grid_parents); re-run it with the ingest ",
      "skipped: `python main.py --skip-ingest`."
    )
  } else if (n_unrooted > 0) {
    paste0(
      n_unrooted, " grid cell(s) name a parent that does not exist. Run ",
      "`python scripts/evaluate.py check` and read C12."
    )
  } else {
    paste0(
      "All ", n_grid, " grid cell(s) are parented, but none descends from the ",
      "units this config names. Widen `study_area`, or inspect the parents: ",
      "SELECT p.admin_level, p.name, COUNT(*) FROM dim_location g ",
      "JOIN dim_location p ON g.parent_location_id = p.location_id ",
      "WHERE g.location_class = 'grid' GROUP BY 1, 2 ORDER BY 3 DESC LIMIT 20;"
    )
  }
  
  cli::cli_abort(c(
    "No grid cells found under the study area.",
    "i" = paste0(nrow(scope), " location row(s) are in scope."),
    "x" = cause
  ))
}

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

.placeholders <- function(n) paste(rep("?", n), collapse = ",")

#' Render a filter value for a cli message. Never returns NULL.
#' @noRd
.fmt_vals <- function(x) {
  if (is.null(x) || length(x) == 0) return("(all)")
  paste0("(", paste(sprintf('"%s"', x), collapse = ", "), ")")
}

#' One COUNT(*) as an integer, or 0 when the query cannot run.
#' @noRd
.scalar_count <- function(sql, db_path, db_url) {
  out <- tryCatch(cdm_query(sql, db_path = db_path, db_url = db_url),
                  error = function(e) NULL)
  if (is.null(out) || nrow(out) == 0) return(0L)
  as.integer(out$n[[1]])
}

#' Warn when a name filter matched more units than it should.
#' @noRd
.warn_many <- function(df, limit = 20L) {
  if (nrow(df) > limit) {
    cli::cli_warn(c(
      paste0("The name filter matched ", nrow(df), " boundary unit(s)."),
      "i" = "Set `study_area.admin_level` to pin the match to one tier."
    ))
  }
  invisible(df)
}

#' The JSON-array expansion expression for a backend.
#' @noRd
.json_expand_sql <- function(backend) {
  switch(
    backend,
    sqlite     = "SELECT value      FROM json_each(?)",
    postgresql = "SELECT value::int FROM jsonb_array_elements_text(?::jsonb)",
    stop("Unsupported backend: ", backend)
  )
}

#' The boundary units matching the filters. Seeds for the subtree walk.
#' @noRd
.loc_rows <- function(countries, locations, admin_level, db_path, db_url) {
  where  <- c("COALESCE(l.location_class, '') = 'boundary'")
  params <- list()
  
  if (length(countries) > 0) {
    where  <- c(where, glue::glue("l.country_code IN ({.placeholders(length(countries))})"))
    params <- c(params, as.list(countries))
  }
  
  if (!is.null(admin_level)) {
    where  <- c(where, "l.admin_level = ?")
    params <- c(params, list(admin_level))
  }
  
  if (length(locations) > 0) {
    parts <- character()
    for (loc in locations) {
      parts  <- c(parts, "(l.name = ? OR l.name LIKE ?)")
      params <- c(params, list(loc, paste0("%", loc, "%")))
    }
    where <- c(where, paste0("(", paste(parts, collapse = " OR "), ")"))
  }
  
  sql <- paste0(
    "SELECT l.location_id, l.name, l.country_code, l.admin_level, ",
    "       COALESCE(l.location_class, 'boundary') AS location_class ",
    "FROM dim_location l WHERE ",
    paste(where, collapse = " AND "),
    " ORDER BY l.admin_level, l.name"
  )
  cdm_query(sql, params, db_path = db_path, db_url = db_url)
}

#' Everything reachable downward from the matched units.
#'
#' One walk, unfiltered by class, so both public resolvers slice the same set
#' and cannot disagree. UNION makes a cyclic parent chain terminate.
#' @noRd
.expand_subtree <- function(seed, db_path, db_url, backend) {
  if (nrow(seed) == 0) return(seed)
  
  json <- jsonlite::toJSON(as.integer(seed$location_id), auto_unbox = FALSE)
  sql  <- glue::glue("
    WITH RECURSIVE subtree(location_id) AS (
        SELECT location_id FROM dim_location
        WHERE location_id IN ({.json_expand_sql(backend)})
        UNION
        SELECT c.location_id
        FROM dim_location c
        JOIN subtree s ON c.parent_location_id = s.location_id
    )
    SELECT DISTINCT l.location_id, l.name, l.country_code, l.admin_level,
           COALESCE(l.location_class, 'boundary') AS location_class
    FROM dim_location l
    JOIN subtree s ON l.location_id = s.location_id
    ORDER BY location_class, l.admin_level, l.name
  ")
  cdm_query(sql, list(json), db_path = db_path, db_url = db_url)
}

#' The full study-area row set, before splitting by class.
#' @noRd
.resolve_scope <- function(countries, locations, admin_level, db_path,
                           db_url, descendants = TRUE) {
  countries <- normalize_all_list(countries)
  if (!is.null(countries)) countries <- toupper(countries)
  locations   <- normalize_all_list(locations)
  admin_level <- normalize_admin_level(admin_level)
  backend     <- cdm_backend(db_path, db_url)
  
  seed <- .loc_rows(countries, locations, admin_level, db_path, db_url)
  
  if (nrow(seed) == 0) {
    tiers <- tryCatch(
      cdm_query(paste0(
        "SELECT admin_level, COUNT(*) AS n FROM dim_location ",
        "WHERE COALESCE(location_class, '') = 'boundary' ",
        "GROUP BY admin_level ORDER BY admin_level"),
        db_path = db_path, db_url = db_url),
      error = function(e) NULL)
    
    present <- if (is.null(tiers) || nrow(tiers) == 0) "(unreadable)"
    else paste0(tiers$admin_level, "=", tiers$n, collapse = ", ")
    
    cli::cli_abort(c(
      "No boundary unit matched the configured filter.",
      "i" = paste0("countries = ", .fmt_vals(countries)),
      "i" = paste0("locations = ", .fmt_vals(locations)),
      "i" = paste0("admin_level = ", admin_level %||% "(any)"),
      "x" = paste0("Boundary units present: ", present),
      "i" = paste0("A name is matched against dim_location.name exactly or as a ",
                   "substring. List the candidates: SELECT name, admin_level, ",
                   "country_code FROM dim_location ",
                   "WHERE location_class = 'boundary' ORDER BY name LIMIT 30;")
    ))
  }
  
  .warn_many(seed)
  
  if (!descendants) {
    return(seed[order(seed$name), , drop = FALSE])
  }
  
  out <- .expand_subtree(seed, db_path, db_url, backend)
  
  cli::cli_inform(c(
    "i" = paste0(nrow(seed), " boundary unit(s) matched; ",
                 nrow(out) - nrow(seed), " descendant row(s) added.")
  ))
  out
}

#' Build a location-filter SQL fragment.
#'
#' Returns list(sql, params). Empty fragment when `location_ids` is NULL or
#' empty. IDs travel as one JSON parameter and are expanded server-side.
#' @noRd
.loc_clause <- function(location_ids, alias = NULL, column = "location_id",
                        backend = "sqlite") {
  if (is.null(location_ids) || length(location_ids) == 0) {
    return(list(sql = "", params = list()))
  }
  
  location_ids <- location_ids[!is.na(location_ids)]
  if (length(location_ids) == 0) {
    return(list(sql = "", params = list()))
  }
  
  prefix <- if (is.null(alias)) column else paste0(alias, ".", column)
  json   <- jsonlite::toJSON(as.integer(location_ids), auto_unbox = FALSE)
  
  list(
    sql    = glue::glue("AND {prefix} IN ({.json_expand_sql(backend)})"),
    params = list(json)
  )
}

.year_filter <- function(cfg, params, alias = "t") {
  if (is.null(cfg$start_year) || is.null(cfg$end_year)) {
    return(list(sql = "", params = params))
  }
  list(
    sql    = sprintf("AND %s.year BETWEEN ? AND ?", alias),
    params = c(params, list(cfg$start_year, cfg$end_year))
  )
}

.disease_filter <- function(cfg, alias = "c", column = "disease_code") {
  if (length(cfg$diseases) == 0) {
    return(list(sql = "", params = list()))
  }
  ph <- .placeholders(length(cfg$diseases))
  list(
    sql    = glue::glue("AND {alias}.{column} IN ({ph})"),
    params = as.list(cfg$diseases)
  )
}

# ---------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------

#' Daily case counts from fact_disease_case, per location.
#'
#' Excludes synthetic rows (identification_method_code = 'ESTIMATE') unless
#' cfg$include_estimated_cases is TRUE. location_id is preserved so per-site
#' analyses can use it; pooled consumers re-aggregate.
#'
#' @export
query_cases <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "c", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "t")
  df_ <- .disease_filter(cfg, alias = "c", column = "disease_code")
  
  params <- c(yf$params, df_$params)
  
  method_filter <- ""
  if (!isTRUE(cfg$include_estimated_cases)) {
    method_filter <- "AND c.identification_method_code <> 'ESTIMATE'"
  }
  
  sql <- glue::glue("
    SELECT t.date          AS date,
           t.year          AS year,
           t.month         AS month,
           t.week          AS week,
           t.season        AS season,
           c.location_id   AS location_id,
           SUM(COALESCE(c.case_count, 1)) AS case_count
    FROM fact_disease_case c
    JOIN dim_time t ON c.date_id_reported = t.date_id
    WHERE 1=1
      {loc$sql}
      {yf$sql}
      {df_$sql}
      {method_filter}
    GROUP BY t.date, t.year, t.month, t.week, t.season, c.location_id
    ORDER BY t.date, c.location_id
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  if (nrow(df)) df$date <- as.Date(df$date)
  df
}

# ---------------------------------------------------------------------------
# Vectors
# ---------------------------------------------------------------------------

#' Vector observations aggregated by date, location and species.
#'
#' The species filter matches exactly (case-insensitive) against
#' dim_vector.species_name. Unknown names abort with what is available.
#'
#' @export
query_vectors <- function(cfg, location_ids = NULL, species_filter = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "o", backend = backend)
  
  species_sql    <- ""
  species_params <- list()
  
  if (!is.null(species_filter) && length(species_filter) > 0) {
    catalogue <- cdm_query_cfg(
      cfg,
      "SELECT DISTINCT species_name FROM dim_vector WHERE species_name IS NOT NULL"
    )$species_name
    
    canonical <- vapply(species_filter, function(want) {
      hit <- catalogue[tolower(catalogue) == tolower(want)]
      if (length(hit) == 0) NA_character_ else hit[1]
    }, character(1))
    
    unknown <- species_filter[is.na(canonical)]
    if (length(unknown) > 0) {
      cli::cli_abort(c(
        "species_filter contains names not present in dim_vector.species_name.",
        "!" = paste0("Unknown: ", .fmt_vals(unknown)),
        "i" = paste0("Available: ", .fmt_vals(sort(catalogue))),
        "i" = "Use `species_filter: [All]` to include every species."
      ))
    }
    
    species_sql    <- glue::glue(
      "AND v.species_name IN ({.placeholders(length(canonical))})"
    )
    species_params <- as.list(canonical)
  }
  
  yf     <- .year_filter(cfg, list(), alias = "t")
  params <- c(loc$params, species_params, yf$params)
  
  sql <- glue::glue("
    SELECT t.date, t.year, t.month,
           o.location_id,
           COALESCE(v.species_name, o.vector_code) AS species_name,
           o.vector_code,
           SUM(o.count)            AS count,
           AVG(o.density_per_trap) AS density_per_trap,
           AVG(o.infection_rate)   AS infection_rate
    FROM fact_vector_observation o
    JOIN dim_time t ON o.date_id = t.date_id
    LEFT JOIN dim_vector v ON o.vector_code = v.vector_code
    WHERE 1=1
      {loc$sql}
      {species_sql}
      {yf$sql}
    GROUP BY t.date, t.year, t.month, o.location_id,
             COALESCE(v.species_name, o.vector_code), o.vector_code
    ORDER BY t.date, o.location_id
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  if (nrow(df)) df$date <- as.Date(df$date)
  df
}

# ---------------------------------------------------------------------------
# Environment
# ---------------------------------------------------------------------------
#' Environment in wide format: one row per date, one column per variable.
#'
#' Aggregated in SQL to the spatial mean per (date, variable). The number of
#' contributing grid cells travels as an attribute, because a mean over 24
#' pixels and a mean over 849 are different quantities and the row count
#' cannot distinguish them.
#'
#' @export
query_environment <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc     <- .loc_clause(location_ids, alias = "e", backend = backend)
  yf      <- .year_filter(cfg, list(), alias = "t")
  
  params <- c(loc$params, as.list(cfg$env_variables), yf$params)
  
  scope_sql <- glue::glue("
    SELECT COUNT(DISTINCT e.location_id) AS n_cells
    FROM fact_environment e
    JOIN dim_time t ON e.date_id = t.date_id
    WHERE 1=1
      {loc$sql}
      AND e.variable IN ({.placeholders(length(cfg$env_variables))})
      {yf$sql}
  ")
  scope     <- cdm_query_cfg(cfg, scope_sql, params)
  n_cells   <- if (nrow(scope) > 0) as.integer(scope$n_cells[[1]]) else 0L
  requested <- length(unique(location_ids[!is.na(location_ids)]))
  
  cli::cli_inform(paste0(
    "Climate: ", n_cells, " of ", requested, " requested grid cell(s) carry ",
    paste(cfg$env_variables, collapse = " and "), " for ",
    cfg$start_year, "-", cfg$end_year, "."))
  
  if (requested > 0 && n_cells > 0 && n_cells < ceiling(0.5 * requested)) {
    cli::cli_warn(c(
      paste0("Environment covers only ", n_cells, " of ", requested,
             " grid cell(s) in scope."),
      "!" = paste0("The spatial mean is an average over ", n_cells,
                   " pixel(s), not over the study area."),
      "i" = paste0("fact_environment holds a sparse scatter of cells; ",
                   "this is the C13 scope, not a query fault.")
    ))
  }
  
  sql <- glue::glue("
    SELECT t.date       AS date,
           t.year       AS year,
           t.month      AS month,
           e.variable   AS variable,
           AVG(e.value) AS value
    FROM fact_environment e
    JOIN dim_time t ON e.date_id = t.date_id
    WHERE 1=1
      {loc$sql}
      AND e.variable IN ({.placeholders(length(cfg$env_variables))})
      {yf$sql}
    GROUP BY t.date, t.year, t.month, e.variable
    ORDER BY t.date, e.variable
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  
  if (nrow(df) == 0) {
    cli::cli_abort(c(
      "query_environment() returned no rows.",
      "i" = paste0("env_variables = ", .fmt_vals(cfg$env_variables)),
      "i" = paste0(length(location_ids), " grid location(s) in scope."),
      "i" = "Check: SELECT variable, COUNT(*) FROM fact_environment GROUP BY variable;"
    ))
  }
  df$date <- as.Date(df$date)
  
  present_vars <- unique(df$variable)
  missing_vars <- setdiff(cfg$env_variables, present_vars)
  if (length(missing_vars) > 0) {
    cli::cli_abort(c(
      "query_environment() returned no rows for some requested variables.",
      "!" = paste0("Missing:  ", .fmt_vals(missing_vars)),
      "i" = paste0("Present:  ", .fmt_vals(sort(present_vars))),
      "i" = "Adjust `env_variables` in config.yml."
    ))
  }
  
  out <- tidyr::pivot_wider(
    df,
    id_cols     = c(date, year, month),
    names_from  = variable,
    values_from = value,
    values_fn   = mean
  )
  attr(out, "cell_coverage") <- c(contributing = n_cells, requested = requested)
  out
}

#' Environment per grid cell, long format, one row per cell-date-variable.
#'
#' The per-site counterpart to query_environment(): keeps location_id so a
#' vector site can be paired with its own climate trace rather than with a
#' spatial mean over every cell in scope.
#'
#' @export
query_environment_cells <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc     <- .loc_clause(location_ids, alias = "e", backend = backend)
  yf      <- .year_filter(cfg, list(), alias = "t")
  
  params <- c(loc$params, as.list(cfg$env_variables), yf$params)
  
  sql <- glue::glue("
    SELECT e.location_id,
           t.date,
           t.year,
           t.month,
           e.variable,
           AVG(e.value) AS value
    FROM fact_environment e
    JOIN dim_time t ON e.date_id = t.date_id
    WHERE 1=1
      {loc$sql}
      AND e.variable IN ({.placeholders(length(cfg$env_variables))})
      {yf$sql}
    GROUP BY e.location_id, t.date, t.year, t.month, e.variable
    ORDER BY e.location_id, t.date
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  
  if (nrow(df) == 0) {
    cli::cli_abort(c(
      "query_environment_cells() returned no rows.",
      "i" = paste0("env_variables = ", .fmt_vals(cfg$env_variables)),
      "i" = paste0(length(location_ids), " grid location(s) in scope."),
      "i" = "Check: SELECT variable, COUNT(*) FROM fact_environment GROUP BY variable;"
    ))
  }
  df$date <- as.Date(df$date)
  
  present <- sort(unique(df$variable))
  missing <- setdiff(cfg$env_variables, present)
  if (length(missing) > 0) {
    cli::cli_abort(c(
      "query_environment_cells(): no rows for some requested variables.",
      "!" = paste0("Missing:  ", .fmt_vals(missing)),
      "i" = paste0("Present:  ", .fmt_vals(present)),
      "i" = "Adjust `env_variables` in config.yml."
    ))
  }
  df
}

#' Centroids and classes for a set of locations
#'
#' Feeds assign_site_grid(). Returns location_class so the caller can split
#' sampling sites from grid cells without a second query.
#'
#' @export
query_location_centroids <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "l", backend = backend)
  sql <- glue::glue("
    SELECT l.location_id,
           l.name,
           COALESCE(l.location_class, '') AS location_class,
           l.admin_level,
           l.centroid_lat,
           l.centroid_lon
    FROM dim_location l
    WHERE l.centroid_lat IS NOT NULL AND l.centroid_lon IS NOT NULL
      {loc$sql}
    ORDER BY l.location_id
  ")
  cdm_query_cfg(cfg, sql, loc$params)
}

# ---------------------------------------------------------------------------
# Interventions
# ---------------------------------------------------------------------------

#' @export
query_interventions <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "i", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "t")
  params <- yf$params
  
  sql <- glue::glue("
    SELECT i.intervention_id,
           i.location_id,
           l.name          AS location_name,
           i.intervention_type,
           i.coverage,
           t.date          AS date,
           t.year          AS year,
           t.month         AS month,
           te.date         AS date_end,
           d.disease_name,
           d.disease_code
    FROM fact_intervention i
    JOIN dim_time t ON i.date_start = t.date_id
    LEFT JOIN dim_time te ON i.date_end = te.date_id
    LEFT JOIN dim_disease  d ON i.target_disease_code = d.disease_code
    LEFT JOIN dim_location l ON i.location_id = l.location_id
    WHERE 1=1
      {loc$sql}
      {yf$sql}
    ORDER BY t.date
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  if (nrow(df)) {
    df$date     <- as.Date(df$date)
    df$date_end <- as.Date(df$date_end)
  }
  df
}

# ---------------------------------------------------------------------------
# Resistance
# ---------------------------------------------------------------------------

#' @export
query_resistance <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "r", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "t")
  params <- yf$params
  
  sql <- glue::glue("
    SELECT r.resistance_id,
           r.location_id,
           t.date,
           t.year,
           t.month,
           COALESCE(v.species_name,      r.vector_code)       AS species_name,
           COALESCE(ins.insecticide_name, r.insecticide_code) AS insecticide_name,
           COALESCE(ins.chemical_class,  'unknown')           AS chemical_class,
           COALESCE(tt.test_type_name,   r.test_type_code)    AS test_type_name,
           r.vector_code,
           r.insecticide_code,
           r.test_type_code,
           r.source_code,
           r.concentration,
           r.exposure_time,
           r.n_insect_tested,
           r.n_insect_susceptible,
           r.n_insect_resistant,
           r.n_insect_dead,
           r.vgsc_n_insect_tested,
           r.vgsc995l_vgsc995l_n,
           r.vgsc995l_vgsc995f_n,
           r.vgsc995f_vgsc995f_n,
           r.vgsc995l_vgsc995s_n,
           r.vgsc995s_vgsc995s_n,
           r.vgsc995f_vgsc995s_n,
           r.vgsc_generation,
           r.mortality,
           r.resistance_status
    FROM fact_insecticide_resistance r
    JOIN dim_time t ON r.date_id = t.date_id
    LEFT JOIN dim_vector              v   ON r.vector_code      = v.vector_code
    LEFT JOIN dim_insecticide         ins ON r.insecticide_code = ins.insecticide_code
    LEFT JOIN dim_resistance_test_type tt ON r.test_type_code   = tt.test_type_code
    WHERE 1=1
      {loc$sql}
      {yf$sql}
    ORDER BY t.date
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  if (nrow(df)) df$date <- as.Date(df$date)
  df
}

# ---------------------------------------------------------------------------
# Bionomics
# ---------------------------------------------------------------------------

#' @export
query_bionomics <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "b", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "t")
  params <- yf$params
  
  sql <- glue::glue("
    SELECT b.bionomics_id,
           b.location_id,
           t.date, t.year, t.month,
           COALESCE(v.species_name, b.vector_code) AS species_name,
           b.vector_code,
           b.biting_rate,
           b.feeding_preference,
           b.biting_location,
           b.resting_behavior,
           b.larval_site_type
    FROM fact_bionomics b
    JOIN dim_time t ON b.date_id = t.date_id
    LEFT JOIN dim_vector v ON b.vector_code = v.vector_code
    WHERE 1=1
      {loc$sql}
      {yf$sql}
    ORDER BY t.date
  ")
  df <- cdm_query_cfg(cfg, sql, params)
  if (nrow(df)) df$date <- as.Date(df$date)
  df
}

# ---------------------------------------------------------------------------
# Burden
# ---------------------------------------------------------------------------

#' Yearly burden on every location in scope, grid cells included.
#'
#' fact_disease_burden is stored on grid cells only, so the caller must pass
#' the grid set as well as the boundary/site set. Passing locations alone
#' returns zero rows and is the mistake this diagnosis exists to name.
#'
#' @export
query_burden <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "b", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "b")
  df_ <- .disease_filter(cfg, alias = "b", column = "disease_code")
  
  params <- c(yf$params, df_$params)
  
  sql <- glue::glue("
    SELECT b.location_id,
           COALESCE(l.location_class, '') AS location_class,
           l.admin_level                  AS admin_level,
           l.name                         AS location_name,
           b.year,
           b.disease_code,
           d.disease_name,
           b.incidence_rate,
           b.prevalence_rate,
           b.mortality_rate,
           b.cases_mean
    FROM fact_disease_burden b
    JOIN dim_disease  d ON b.disease_code = d.disease_code
    LEFT JOIN dim_location l ON b.location_id = l.location_id
    WHERE 1=1
      {loc$sql}
      {yf$sql}
      {df_$sql}
    ORDER BY b.year, b.location_id
  ")
  out <- cdm_query_cfg(cfg, sql, params)
  
  if (nrow(out) > 0) return(out)
  
  n_total <- .scalar_count(
    "SELECT COUNT(*) AS n FROM fact_disease_burden", cfg$db_path, cfg$db_url)
  n_grid <- .scalar_count(paste0(
    "SELECT COUNT(*) AS n FROM fact_disease_burden b ",
    "JOIN dim_location l ON b.location_id = l.location_id ",
    "WHERE l.location_class = 'grid'"), cfg$db_path, cfg$db_url)
  n_years <- .scalar_count(paste0(
    "SELECT COUNT(DISTINCT year) AS n FROM fact_disease_burden"),
    cfg$db_path, cfg$db_url)
  
  cause <- if (n_total == 0) {
    paste0(
      "fact_disease_case expansion is disabled, so this table holds no rows. ",
      "Modelled burden lives in fact_disease_burden; check that the ETL wrote it: ",
      "SELECT COUNT(*) FROM fact_disease_burden;"
    )
  } else if (n_grid == n_total && length(location_ids) > 0) {
    paste0(
      "All ", n_total, " burden row(s) sit on class 'grid'. The location set ",
      "passed in holds ", length(location_ids), " row(s), and none is a grid ",
      "cell. Pass grid_locations$location_id as well: ",
      "query_burden(cfg, c(locations$location_id, grid_locations$location_id))."
    )
  } else {
    paste0(
      n_total, " burden row(s) exist across ", n_years, " year(s), but none ",
      "falls in this location and year window. Widen `study_area` or the year ",
      "range; `diseases` may also have filtered everything out."
    )
  }
  
  cli::cli_abort(c("query_burden() returned no rows.", "x" = cause))
}

# ---------------------------------------------------------------------------
# Socioeconomic
# ---------------------------------------------------------------------------

#' @export
query_socioeconomic <- function(cfg, location_ids = NULL) {
  backend <- cdm_backend(cfg$db_path, cfg$db_url)
  loc <- .loc_clause(location_ids, alias = "s", backend = backend)
  yf  <- .year_filter(cfg, loc$params, alias = "s")
  params <- yf$params
  
  sql <- glue::glue("
    SELECT s.year,
           s.indicator_value,
           i.indicator_name,
           i.indicator_code,
           i.unit,
           l.name AS location_name
    FROM fact_socioeconomic_condition s
    JOIN dim_socioeconomic_indicator i ON s.indicator_code = i.indicator_code
    LEFT JOIN dim_location l ON s.location_id = l.location_id
    WHERE 1=1
      {loc$sql}
      {yf$sql}
    ORDER BY s.year
  ")
  cdm_query_cfg(cfg, sql, params)
}