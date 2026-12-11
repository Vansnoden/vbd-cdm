# R/config.R
#
# Configuration layer. Reads config.yml directly via yaml::read_yaml() and
# produces the `cfg` object that every target above Layer 1 receives.
#
# Two top-level blocks:
#   vbd-cdm-analysis : what to analyse
#   database         : where the CDM lives

# ---------------------------------------------------------------------------
# Vocabulary of the two location columns
#
# admin_level answers "which tier contains this row": admin0..admin3 or NULL.
# location_class answers "what is this row": boundary, grid, site, occurrence.
# They are different questions and neither may be used for the other.
# ---------------------------------------------------------------------------

CDM_ADMIN_TIERS <- c("admin0", "admin1", "admin2", "admin3")

CDM_LOCATION_CLASSES <- c("boundary", "grid", "site", "occurrence")

# ---------------------------------------------------------------------------
# Internal: read config.yml once per call
# ---------------------------------------------------------------------------

.read_yaml_config <- function(path = "config.yml") {
  yaml_path <- here::here(path)
  if (!fs::file_exists(yaml_path)) {
    cli::cli_abort("config.yml not found at {.file {yaml_path}}.")
  }
  yaml::read_yaml(yaml_path)
}

# ---------------------------------------------------------------------------
# Accessors
# ---------------------------------------------------------------------------

#' Read a required value from the analysis config block.
read_cfg <- function(key, config_name = "vbd-cdm-analysis", path = "config.yml") {
  cfg_data <- .read_yaml_config(path)
  block <- cfg_data[[config_name]]
  if (is.null(block)) {
    cli::cli_abort("Config block {.val {config_name}} not found in config.yml.")
  }
  val <- block[[key]]
  if (is.null(val)) {
    cli::cli_abort(c(
      "Required config key {.val {key}} not found in {.val {config_name}}.",
      "i" = "Add it to config.yml or use read_cfg_opt() with a default."
    ))
  }
  val
}

#' Read an optional value from the analysis config block.
read_cfg_opt <- function(key, default = NULL, config_name = "vbd-cdm-analysis",
                         path = "config.yml") {
  cfg_data <- .read_yaml_config(path)
  block <- cfg_data[[config_name]]
  if (is.null(block)) return(default)
  val <- block[[key]]
  if (is.null(val)) default else val
}

#' Read the sibling `database:` block from config.yml.
read_db_block <- function(path = "config.yml") {
  cfg_data <- .read_yaml_config(path)
  cfg_data$database
}

# ---------------------------------------------------------------------------
# Normalisation helpers
# ---------------------------------------------------------------------------

`%||%` <- function(a, b) if (is.null(a)) b else a

#' Normalise a YAML list to NULL-or-character-vector.
#'
#' `NULL`, `[]`, `["ALL"]`, `["all"]`, and `["*"]` all mean "no filter" and
#' return NULL. Mixing "ALL" with explicit values is an error.
#'
#' @noRd
normalize_all_list <- function(x) {
  if (is.null(x)) return(NULL)
  if (is.list(x) && length(x) == 0) return(NULL)
  vals <- unlist(x, use.names = FALSE)
  if (length(vals) == 0) return(NULL)
  vals <- trimws(as.character(vals))
  vals <- vals[nzchar(vals)]
  if (length(vals) == 0) return(NULL)
  lower <- tolower(vals)
  all_tokens <- c("all", "any", "*")
  if (all(lower %in% all_tokens)) return(NULL)
  if (any(lower %in% all_tokens)) {
    cli::cli_abort(c(
      "Cannot mix 'ALL' with explicit values in the same list.",
      "i" = "Use either `[\"ALL\"]` or a list of specific values, not both."
    ))
  }
  vals
}

#' Normalise an admin_level to a tier, or NULL.
#'
#' `admin_level` holds the tier that contains a row, and nothing else. A
#' location class is rejected here because accepting it would put "grid" in a
#' column that every downstream query reads as a tier.
#'
#' @noRd
normalize_admin_level <- function(x) {
  if (is.null(x)) return(NULL)
  if (is.list(x) && length(x) == 0) return(NULL)
  vals <- unlist(x, use.names = FALSE)
  if (length(vals) == 0) return(NULL)
  vals <- trimws(tolower(as.character(vals)))
  vals <- vals[nzchar(vals)]
  if (length(vals) == 0) return(NULL)
  if (length(vals) > 1) {
    cli::cli_abort(c(
      "admin_level takes one tier, not a list.",
      "x" = "Got {.val {vals}}."
    ))
  }
  val <- vals[[1]]
  if (val == "country") return("admin0")
  if (val %in% CDM_ADMIN_TIERS) return(val)
  if (val %in% CDM_LOCATION_CLASSES) {
    cli::cli_abort(c(
      "{.val {val}} is a location class, not an administrative tier.",
      "i" = "admin_level holds only {.val {CDM_ADMIN_TIERS}}.",
      "i" = "A grid cell carries a class of 'grid' and the tier that contains it."
    ))
  }
  cli::cli_abort(c(
    "Unknown admin_level {.val {val}}.",
    "i" = "Expected one of {.val {CDM_ADMIN_TIERS}} or {.val {'country'}}."
  ))
}

#' Normalise a location_class, or NULL.
#' @noRd
normalize_location_class <- function(x) {
  if (is.null(x)) return(NULL)
  vals <- unlist(x, use.names = FALSE)
  if (length(vals) == 0) return(NULL)
  vals <- trimws(tolower(as.character(vals)))
  vals <- vals[nzchar(vals)]
  if (length(vals) == 0) return(NULL)
  bad <- setdiff(vals, CDM_LOCATION_CLASSES)
  if (length(bad) > 0) {
    cli::cli_abort(c(
      "Unknown location_class {.val {bad}}.",
      "i" = "Expected one of {.val {CDM_LOCATION_CLASSES}}."
    ))
  }
  vals
}

#' Normalise the `study_area:` block into `list(admin_level, names)`.
#' @noRd
normalize_study_area <- function(x) {
  empty <- list(admin_level = NULL, names = NULL)
  if (is.null(x)) return(empty)
  if (!is.list(x)) {
    cli::cli_abort(c(
      "`study_area` must be a mapping with `admin_level` and `names`.",
      "x" = "Got {.cls {class(x)}}."
    ))
  }
  if (!is.null(names(x)) && all(nzchar(names(x)))) {
    block <- x
  } else {
    block <- tryCatch(.normalize_db_block(x), error = function(e) NULL)
    if (is.null(block)) {
      cli::cli_abort("`study_area` must be a mapping, not a bare list.")
    }
  }
  unknown <- setdiff(names(block), c("admin_level", "names"))
  if (length(unknown) > 0) {
    cli::cli_abort(c(
      "Unknown key(s) in `study_area`: {.val {unknown}}.",
      "i" = "Accepted: {.field admin_level}, {.field names}."
    ))
  }
  list(
    admin_level = normalize_admin_level(block$admin_level),
    names       = normalize_all_list(block$names)
  )
}

#' Coerce a YAML block into a named list.
#' @noRd
.normalize_db_block <- function(x) {
  if (is.null(x) || length(x) == 0) return(NULL)
  if (!is.list(x)) return(NULL)
  if (!is.null(names(x)) && all(nzchar(names(x)))) return(x)
  merged <- list()
  for (item in x) {
    if (is.list(item) && !is.null(names(item))) {
      merged <- c(merged, item)
    }
  }
  if (length(merged) == 0) NULL else merged
}

#' Resolve the `database:` block into (db_path, db_url).
#' @noRd
resolve_database <- function(db_block) {
  db_block <- .normalize_db_block(db_block)
  
  if (!is.null(db_block) && !is.null(db_block$postgres)) {
    pg <- .normalize_db_block(db_block$postgres)
    required <- c("host", "port", "username", "password")
    if (!is.null(pg) && all(required %in% names(pg))) {
      dbname <- pg$dbname %||% "vbd_cdm"
      url <- sprintf("postgresql://%s:%s@%s:%s/%s",
                     pg$username, pg$password, pg$host, pg$port, dbname)
      return(list(db_path = NULL, db_url = url))
    }
    cli::cli_warn(c(
      "`database.postgres` is present but incomplete.",
      "i" = "Required: {.field host}, {.field port}, {.field username}, {.field password}.",
      "i" = "Falling back to sqlite / DATABASE_URL."
    ))
  }
  
  if (!is.null(db_block) && !is.null(db_block$sqlite)) {
    sq <- .normalize_db_block(db_block$sqlite)
    if (!is.null(sq) && !is.null(sq$db_path) && nzchar(sq$db_path)) {
      return(list(db_path = sq$db_path, db_url = NULL))
    }
  }
  
  url <- Sys.getenv("DATABASE_URL", unset = "")
  if (nzchar(url)) return(list(db_path = NULL, db_url = url))
  
  list(db_path = NULL, db_url = NULL)
}

# ---------------------------------------------------------------------------
# new_analysis_config()
# ---------------------------------------------------------------------------

#' Build a run configuration
#'
#' @param study_name              Human-readable study name.
#' @param countries               ISO alpha-2 codes, or NULL for every country.
#' @param locations               Location names matched against
#'                                dim_location.name, or NULL for every location
#'                                inside the country filter.
#' @param study_area              `list(admin_level = , names = )`. When names
#'                                is set it supplies `locations`, and
#'                                admin_level restricts the match to one tier.
#' @param admin_level             Tier to match names at. Overrides the value
#'                                in `study_area` when both are given.
#' @param start_year,end_year     Integers.
#' @param diseases                dim_disease.disease_code values, or NULL.
#' @param include_estimated_cases Include rows with
#'                                identification_method_code = 'ESTIMATE'.
#' @param env_variables           fact_environment variable names.
#' @param species_filter          dim_vector.species_name values, or NULL.
#' @param max_lag_months          Integer, maximum lag for lag analyses.
#' @param db_path                 SQLite database path (may be NULL).
#' @param db_url                  Full connection URL (may be NULL).
#' @param output_dir              Where targets writes figures/data/reports.
new_analysis_config <- function(study_name,
                                countries               = NULL,
                                locations               = NULL,
                                study_area              = NULL,
                                admin_level             = NULL,
                                start_year              = 1990L,
                                end_year                = 2024L,
                                diseases                = NULL,
                                include_estimated_cases = FALSE,
                                env_variables           = c("2t", "tp"),
                                species_filter          = NULL,
                                max_lag_months          = 6L,
                                db_path                 = NULL,
                                db_url                  = NULL,
                                output_dir              = "outputs/analysis") {
  
  countries <- normalize_all_list(countries)
  if (!is.null(countries)) countries <- toupper(countries)
  
  area <- normalize_study_area(study_area)
  locations <- normalize_all_list(locations)
  
  if (!is.null(locations) && !is.null(area$names)) {
    same <- identical(sort(locations), sort(area$names))
    if (!same) {
      cli::cli_abort(c(
        "`locations` and `study_area.names` both set and they disagree.",
        "x" = "locations:        {.val {locations}}",
        "x" = "study_area.names: {.val {area$names}}",
        "i" = "Use `study_area` with `admin_level`, or `locations` alone."
      ))
    }
  }
  if (is.null(locations)) locations <- area$names
  
  admin_level <- normalize_admin_level(admin_level %||% area$admin_level)
  
  if (!is.null(admin_level) && is.null(locations)) {
    cli::cli_warn(c(
      "`study_area.admin_level` is set with no names.",
      "i" = "Every {.val {admin_level}} unit in the country filter will be used."
    ))
  }
  
  diseases <- normalize_all_list(diseases)
  
  env_variables <- as.character(unlist(env_variables, use.names = FALSE))
  if (length(env_variables) == 0) {
    cli::cli_abort("`env_variables` must contain at least one variable name.")
  }
  
  species_filter <- normalize_all_list(species_filter)
  
  structure(
    list(
      study_name              = study_name,
      countries               = countries,
      locations               = locations,
      admin_level             = admin_level,
      study_area              = list(admin_level = admin_level,
                                     names = locations),
      start_year              = as.integer(start_year),
      end_year                = as.integer(end_year),
      diseases                = diseases,
      include_estimated_cases = isTRUE(include_estimated_cases),
      env_variables           = env_variables,
      species_filter          = species_filter,
      max_lag_months          = as.integer(max_lag_months),
      db_path                 = db_path,
      db_url                  = db_url,
      output_dir              = output_dir
    ),
    class = "analysis_config"
  )
}