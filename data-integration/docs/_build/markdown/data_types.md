# Supported data types

The CDM supports the integration of nineteen extensions across nine format
families. Each family has its own set of parameters or options during
configuration; the family determines how a file is read, and the mapping file
determines what its columns mean.

|   # | Family             | Extensions   | Reader                            | Chunkable   |
|-----|--------------------|--------------|-----------------------------------|-------------|
|   1 | Delimited text     | `.csv`       | `pandas.read_csv`                 | yes         |
|   2 | Delimited text     | `.tsv`       | `pandas.read_csv(sep="\t")`       | yes         |
|   3 | Markup             | `.json`      | `pandas.read_json`                | by line     |
|   4 | Markup             | `.xml`       | `xml.etree.ElementTree.iterparse` | streaming   |
|   5 | Spreadsheet        | `.xlsx`      | `calamine`, then `openpyxl`       | no          |
|   6 | Spreadsheet        | `.xls`       | `calamine`                        | no          |
|   7 | Statistics package | `.dta`       | `pyreadstat`                      | yes         |
|   8 | Statistics package | `.sav`       | `pyreadstat`                      | yes         |
|   9 | Statistics package | `.sas7bdat`  | `pyreadstat`                      | yes         |
|  10 | Vector geodata     | `.geojson`   | `pyogrio`                         | no          |
|  11 | Vector geodata     | `.gpkg`      | `pyogrio`                         | by layer    |
|  12 | Vector geodata     | `.shp`       | `pyogrio`                         | no          |
|  13 | Gridded array      | `.nc`        | `xarray`                          | yes         |
|  14 | Gridded array      | `.nc4`       | `xarray`                          | yes         |
|  15 | Gridded array      | `.grib`      | `cfgrib` through `xarray`         | yes         |
|  16 | Gridded array      | `.grib2`     | `cfgrib` through `xarray`         | yes         |
|  17 | Raster             | `.tif`       | `rioxarray`                       | windowed    |
|  18 | Raster             | `.tiff`      | `rioxarray`                       | windowed    |
|  19 | Raster             | `.cog`       | `rioxarray`                       | windowed    |

Two clarifications that a shorter list does not carry:

**`.tif` and `.tiff` are the same reader.** Both dispatch to `rioxarray`; the
distinction is a filename convention, not a format. `.cog` is a *Cloud
Optimized* GeoTIFF and is read by the same path, so a windowed read on a `.cog`
is remote-friendly while the other two are not.

**`.grib2` is a distinct extension to dispatch on, not a distinct format.**
`cfgrib` handles both; the extractor lists it because source files are named
that way and a missing dispatch entry would fail before the reader is reached.

One further extension is accepted but not counted above: `csv` sources may also
be supplied as `.txt` with an explicit `sep`, which uses the same reader and no
separate dispatch entry. Prefer `.csv`.
