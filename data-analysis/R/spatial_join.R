# R/spatial_join.R
#
# Pair a vector sampling site with the environment grid cell it falls in.
# Pure: tibbles in, tibble out. The centroids arrive from db_queries.R.

#' Assign each site to the nearest environment grid cell
#'
#' @param sites        Tibble: location_id, centroid_lat, centroid_lon.
#' @param grid_cells   Tibble: location_id, centroid_lat, centroid_lon.
#' @param max_distance_km Sites farther than this from every cell are dropped.
#' @return Tibble: location_id, grid_location_id, grid_distance_km.
#' @export
assign_site_grid <- function(sites, grid_cells, max_distance_km = 10) {
  keep <- c("location_id", "centroid_lat", "centroid_lon")
  sites <- as.data.frame(sites)[, keep, drop = FALSE]
  cells <- as.data.frame(grid_cells)[, keep, drop = FALSE]
  
  sites <- sites[stats::complete.cases(sites), , drop = FALSE]
  cells <- cells[stats::complete.cases(cells), , drop = FALSE]
  if (nrow(sites) == 0 || nrow(cells) == 0) {
    return(tibble::tibble(location_id = integer(), grid_location_id = integer(),
                          grid_distance_km = numeric()))
  }
  
  # Lowest location_id first: which.min() then breaks a distance tie on id.
  cells <- cells[order(cells$location_id), , drop = FALSE]
  
  rad <- pi / 180
  s_lat <- sites$centroid_lat * rad
  c_lat <- cells$centroid_lat * rad
  # Haversine as a cross product of rows (sites) against columns (cells).
  dlat <- outer(s_lat, c_lat, "-") / 2
  dlon <- outer(sites$centroid_lon * rad, cells$centroid_lon * rad, "-") / 2
  a <- sin(dlat)^2 + outer(cos(s_lat), cos(c_lat), "*") * sin(dlon)^2
  a[a > 1] <- 1
  distance <- 2 * 6371.0088 * asin(sqrt(a))
  
  nearest <- apply(distance, 1, which.min)
  km <- distance[cbind(seq_len(nrow(sites)), nearest)]
  
  out <- tibble::tibble(
    location_id      = as.integer(sites$location_id),
    grid_location_id = as.integer(cells$location_id[nearest]),
    grid_distance_km = as.numeric(km)
  )
  
  dropped <- sum(out$grid_distance_km > max_distance_km)
  if (dropped > 0) {
    cli::cli_warn(c(
      "{dropped} of {nrow(out)} site(s) are farther than {max_distance_km} km
       from every grid cell and were not paired.",
      "i" = "Raise `grid_match_max_distance_km` or inspect the grid extent."
    ))
  }
  out[out$grid_distance_km <= max_distance_km, , drop = FALSE]
}

#' Per-site pairing summary, for the QA report
#'
#' @param site_grid Output of assign_site_grid().
#' @return A one-row tibble.
#' @export
summarise_site_grid <- function(site_grid) {
  tibble::tibble(
    sites_paired      = nrow(site_grid),
    sites_unpaired    = NA_integer_,
    distinct_cells    = dplyr::n_distinct(site_grid$grid_location_id),
    median_distance_km = if (nrow(site_grid)) stats::median(site_grid$grid_distance_km) else NA_real_,
    max_distance_km   = if (nrow(site_grid)) max(site_grid$grid_distance_km) else NA_real_
  )
}