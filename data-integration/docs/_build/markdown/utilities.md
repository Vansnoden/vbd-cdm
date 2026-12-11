# Utilities reference

## `database.geoutils`

Country resolution from coordinates. Point-in-polygon against the configured
level-0 boundaries first; the reverse geocoder only when no boundary index is
loadable. `utilities.consolidation` re-exports these names for backward
compatibility, so both import paths work, but this module is the definition.

| [`database.geoutils.set_boundary_path`](generated/database.geoutils.set_boundary_path.md#database.geoutils.set_boundary_path)                   | Set the GADM file country resolution reads, and drop cached lookups.    |
|-------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------|
| [`database.geoutils.boundary_path`](generated/database.geoutils.boundary_path.md#database.geoutils.boundary_path)                               | The configured GADM file, from a setter call or `VBD_ADMIN_BOUNDARIES`. |
| [`database.geoutils.get_country_from_coords`](generated/database.geoutils.get_country_from_coords.md#database.geoutils.get_country_from_coords) | Country name and ISO2 for a coordinate, or `(None, None)`.              |
| [`database.geoutils.get_iso_country_code`](generated/database.geoutils.get_iso_country_code.md#database.geoutils.get_iso_country_code)          | ISO 3166-1 alpha-2 code for a name, alias, or alpha-2/alpha-3 code.     |
| [`database.geoutils.get_country_name`](generated/database.geoutils.get_country_name.md#database.geoutils.get_country_name)                      | Country name for an ISO alpha-2 code, or None.                          |
| [`database.geoutils.haversine_distance`](generated/database.geoutils.haversine_distance.md#database.geoutils.haversine_distance)                | Great-circle distance between two points, in kilometres.                |

Note on the ladder. `get_country_from_coords` resolves in two steps and never
guesses: the polygon index answers for any coordinate inside a configured
boundary file, and the reverse geocoder is consulted only when no boundary index
can be loaded at all. A coordinate outside every polygon and every geocoder
result returns `(None, None)` rather than a nearest-country approximation. That
is why a CDM can hold rows with a null `country_code` in a country whose
boundary file is configured: the row’s centroid fell outside it.

## `utilities.consolidation`

| [`utilities.consolidation.DataConsolidator`](generated/utilities.consolidation.DataConsolidator.md#utilities.consolidation.DataConsolidator)                            | Consolidation phases over one CDM session.                                |
|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------|
| [`utilities.consolidation.enrich_location_dataframe`](generated/utilities.consolidation.enrich_location_dataframe.md#utilities.consolidation.enrich_location_dataframe) | Fill missing country_code/country_name from centroids, in canonical form. |
| [`utilities.consolidation.run_consolidation`](generated/utilities.consolidation.run_consolidation.md#utilities.consolidation.run_consolidation)                         | Run consolidation and always `close()`, the only drain of the buffer.     |

The class and tier assignment described in [ETL pipeline](etl.md) stage A6b is a phase
inside `DataConsolidator.consolidate_all`, not a module-level function, and
carries no separate documentation page. The distinction it enforces is stated in
[The VBD CDM contract](cdm_contract.md) §5.2: `location_class` records what a row *is* (boundary,
grid, site, occurrence), `admin_level` records which tier *contains* it, and a
row that resolves no boundary keeps a null `admin_level` so that an unplaceable
location is recognisable.

## `utilities.data_transform_library`

| [`utilities.data_transform_library.cog_to_df`](generated/utilities.data_transform_library.cog_to_df.md#utilities.data_transform_library.cog_to_df)                                              | Convert Cloud Optimized GeoTIFF (COG) or regular GeoTIFF to DataFrame.                   |
|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------|
| [`utilities.data_transform_library.tif_to_df_chunked`](generated/utilities.data_transform_library.tif_to_df_chunked.md#utilities.data_transform_library.tif_to_df_chunked)                      | Generator that yields DataFrames for each block of a GeoTIFF.                            |
| [`utilities.data_transform_library.nc_to_df`](generated/utilities.data_transform_library.nc_to_df.md#utilities.data_transform_library.nc_to_df)                                                 | Convert NetCDF (.nc or .nc4) to DataFrame, optionally selecting variable and time index. |
| [`utilities.data_transform_library.grib_to_df`](generated/utilities.data_transform_library.grib_to_df.md#utilities.data_transform_library.grib_to_df)                                           | Convert GRIB file to DataFrame (uses cfgrib engine).                                     |
| [`utilities.data_transform_library.timeseries_to_df`](generated/utilities.data_transform_library.timeseries_to_df.md#utilities.data_transform_library.timeseries_to_df)                         | Extract all time steps for given variables into a single DataFrame.                      |
| [`utilities.data_transform_library.timeseries_to_df_chunked`](generated/utilities.data_transform_library.timeseries_to_df_chunked.md#utilities.data_transform_library.timeseries_to_df_chunked) | Process timeseries data in chunks along the time dimension.                              |
| [`utilities.data_transform_library.dta_to_df`](generated/utilities.data_transform_library.dta_to_df.md#utilities.data_transform_library.dta_to_df)                                              | Convert Stata .dta file to DataFrame.                                                    |
| [`utilities.data_transform_library.geojson_to_df`](generated/utilities.data_transform_library.geojson_to_df.md#utilities.data_transform_library.geojson_to_df)                                  | Convert GeoJSON to DataFrame (drops geometry).                                           |
| [`utilities.data_transform_library.load_yaml_config`](generated/utilities.data_transform_library.load_yaml_config.md#utilities.data_transform_library.load_yaml_config)                         | Load YAML configuration file into a dictionary.                                          |

## `utilities.data_filter_library`

| [`utilities.data_filter_library.clip_era5_by_shapefile`](generated/utilities.data_filter_library.clip_era5_by_shapefile.md#utilities.data_filter_library.clip_era5_by_shapefile)   | Clip ERA5-Land GRIB files to features from any shapefile.                           |
|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------|
| [`utilities.data_filter_library.clip_era5_to_region`](generated/utilities.data_filter_library.clip_era5_to_region.md#utilities.data_filter_library.clip_era5_to_region)            | Clip ERA5 data to a custom geometry (GeoDataFrame, GeoSeries, or Shapely geometry). |
| [`utilities.data_filter_library.batch_clip_era5`](generated/utilities.data_filter_library.batch_clip_era5.md#utilities.data_filter_library.batch_clip_era5)                        | Batch clip multiple GRIB files using the same shapefile and filters.                |
| [`utilities.data_filter_library.ensure_dates_exist`](generated/utilities.data_filter_library.ensure_dates_exist.md#utilities.data_filter_library.ensure_dates_exist)               | Insert the `dim_time` rows covering `[start_date, end_date]`.                       |

## `utilities.database_summary`

| [`utilities.database_summary.schema_summary_to_csv`](generated/utilities.database_summary.schema_summary_to_csv.md#utilities.database_summary.schema_summary_to_csv)          | One row per table: columns, indexes, foreign keys, rows, size.   |
|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------|
| [`utilities.database_summary.detailed_table_info`](generated/utilities.database_summary.detailed_table_info.md#utilities.database_summary.detailed_table_info)                | Column-level metadata for one table.                             |
| [`utilities.database_summary.compare_schemas`](generated/utilities.database_summary.compare_schemas.md#utilities.database_summary.compare_schemas)                            | Diff the current schema against the last saved baseline.         |
| [`utilities.database_summary.export_all_table_samples`](generated/utilities.database_summary.export_all_table_samples.md#utilities.database_summary.export_all_table_samples) | Write `<table>_sample.csv` for every table.                      |
| [`utilities.database_summary.get_database_metadata`](generated/utilities.database_summary.get_database_metadata.md#utilities.database_summary.get_database_metadata)          | Primary keys, foreign keys and unique constraints per table.     |

## `export_to_csv.py`

A standalone script at the project root. Streams the CDM to CSV for sharing.
Not part of the ingest pipeline; does not modify the database.

```bash
python scripts/export_to_csv.py                    # single wide-union CSV
python scripts/export_to_csv.py --per-table        # one CSV per fact table, zipped
python scripts/export_to_csv.py --no-dims          # raw FK codes, no joins
python scripts/export_to_csv.py --limit 5000       # smoke test
python scripts/export_to_csv.py --chunk-size 20000 # rows per streaming chunk
```

### Modes

* **Single CSV (default).** Every fact observation becomes one row. Columns
  that do not apply to a given row are left blank. Column order places
  common dimension fields first (`fact_table`, `fact_id`,
  `location_id`, `location_name`, `country_code`, `date_id`,
  `year`, `species_name`, …) followed by fact-specific columns
  alphabetically. Simple to open and filter in Excel or pandas; larger on
  disk because of the padding.
* **Per-table zip (\`\`–per-table\`\`).** Writes one denormalized CSV per fact
  table, plus a `README.txt` manifest, and bundles them into a zip. Each
  CSV has its own clean header with only the columns that table uses.

One column the export does **not** currently carry is
`dim_location.location_class`. A consumer filtering on `admin_level` alone
will mix boundary units, sites and raster cells; if that distinction matters to
your use of the export, add the column to `COMMON_COLUMNS` at the top of the
script rather than post-filtering the CSV.

### Memory

The script streams with `pd.read_sql_query(..., chunksize=N)` and writes
each chunk to the output file before reading the next. Peak memory is one
chunk plus a file handle, independent of database size.

Header discovery for the single-CSV mode is done with a `LIMIT 0` read on
each fact query, which fetches zero rows but returns the correct column
metadata.

### Column layout

The canonical order for the wide-union CSV is declared in `COMMON_COLUMNS`
at the top of the script. Columns that are not listed there are appended
alphabetically after the common block, so a new fact-specific column always
lands at the tail without disturbing the leading schema.
