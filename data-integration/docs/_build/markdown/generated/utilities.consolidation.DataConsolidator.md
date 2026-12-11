# utilities.consolidation.DataConsolidator

### *class* utilities.consolidation.DataConsolidator(session: [Session](https://docs.sqlalchemy.org/en/20/orm/session_api.html#sqlalchemy.orm.Session) | [None](https://docs.python.org/3/builtins/constants.html#None) = None)

Bases: [`object`](https://docs.python.org/3/builtins/functions.html#object)

Consolidation phases over one CDM session.

#### \_\_init_\_(session: [Session](https://docs.sqlalchemy.org/en/20/orm/session_api.html#sqlalchemy.orm.Session) | [None](https://docs.python.org/3/builtins/constants.html#None) = None)

### Methods

| [`__init__`](#id0)([session])                                                                                            |                                                                      |
|--------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------|
| [`align_all_foreign_keys`](#utilities.consolidation.DataConsolidator.align_all_foreign_keys)([dry_run])                  | Audit fact FKs that name no dimension row, before grouping by them.  |
| [`close`](#utilities.consolidation.DataConsolidator.close)()                                                             | Drain the pending resolution buffer, record the ledger size, close.  |
| [`consolidate_all`](#utilities.consolidation.DataConsolidator.consolidate_all)([gadm_gpkg, country_codes, ...])          | Run every phase in the one safe order.                               |
| [`consolidate_locations`](#utilities.consolidation.DataConsolidator.consolidate_locations)(\*[, gadm_gpkg, ...])         | A6a country, classes, chain, one root per country, hierarchy, grid.  |
| [`consolidate_vocabulary`](#utilities.consolidation.DataConsolidator.consolidate_vocabulary)([merge_policies, ...])      | Merge every dimension in the catalog, not only the packed ones.      |
| [`detect_duplicates`](#utilities.consolidation.DataConsolidator.detect_duplicates)([tables, registry, max_groups])       | Read-only duplicate and conflicting-concept report per dimension.    |
| [`expand_burden_to_daily`](#utilities.consolidation.DataConsolidator.expand_burden_to_daily)([force, seed, ...])         | Expand yearly burden into daily cases.                               |
| [`fix_location_country_codes`](#utilities.consolidation.DataConsolidator.fix_location_country_codes)()                   | Deprecated: `standardize_country_codes` also fixes the spelling.     |
| [`fix_orphaned_burden_records`](#utilities.consolidation.DataConsolidator.fix_orphaned_burden_records)()                 | Re-point burden rows whose `location_id` names no location.          |
| [`normalize_location_classes`](#utilities.consolidation.DataConsolidator.normalize_location_classes)(\*[, dry_run, ...]) | Split what a row is (location_class) from the tier containing it.    |
| [`resolve_fact_table_duplicates`](#utilities.consolidation.DataConsolidator.resolve_fact_table_duplicates)()             | Collapse in-batch duplicate groups in every fact table, by its spec. |
| [`resolve_location_names`](#utilities.consolidation.DataConsolidator.resolve_location_names)(\*[, gadm_gpkg, ...])       | Name every location from its coordinates, deepest polygon first.     |
| [`standardize_country_codes`](#utilities.consolidation.DataConsolidator.standardize_country_codes)(\*[, dry_run, ...])   | Canonicalise country_code to ISO2 and country_name to its label.     |
| [`standardize_vocabularies`](#utilities.consolidation.DataConsolidator.standardize_vocabularies)([vocab_dir, ...])       | Deprecated public name for `_standardize_vocabularies()`.            |
| [`summarize_locations`](#utilities.consolidation.DataConsolidator.summarize_locations)(\*[, registry, sample_limit])     | Read-only description of dim_location: coverage, hierarchy, names.   |
| [`validate_country_codes`](#utilities.consolidation.DataConsolidator.validate_country_codes)()                           | Country coverage, per-code counts, and code/name consistency.        |

#### \_\_init_\_(session: [Session](https://docs.sqlalchemy.org/en/20/orm/session_api.html#sqlalchemy.orm.Session) | [None](https://docs.python.org/3/builtins/constants.html#None) = None)

#### standardize_country_codes(\*, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, fill_from_geometry: [bool](https://docs.python.org/3/builtins/functions.html#bool) = True, audit_geometry: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, sample_limit: [int](https://docs.python.org/3/builtins/functions.html#int) = 10) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Canonicalise country_code to ISO2 and country_name to its label.
Ladder: code, then name, then centroid; geometry fills a blank only.

#### fix_location_country_codes() → [int](https://docs.python.org/3/builtins/functions.html#int)

Deprecated: `standardize_country_codes` also fixes the spelling.

#### consolidate_locations(\*, gadm_gpkg: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, country_codes: [Iterable](https://docs.python.org/3/library/typing.html#typing.Iterable)[[str](https://docs.python.org/3/builtins/stdtypes.html#str)] = (), dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, audit_country_geometry: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

A6a country, classes, chain, one root per country, hierarchy, grid.

#### resolve_location_names(\*, gadm_gpkg: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, include_grid: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, overwrite_human: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, similarity_threshold: [float](https://docs.python.org/3/builtins/functions.html#float) = 0.8, max_distance_km: [float](https://docs.python.org/3/builtins/functions.html#float) = 25.0, token_fallback: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, precision: [float](https://docs.python.org/3/builtins/functions.html#float) | [None](https://docs.python.org/3/builtins/constants.html#None) = 1e-05, sample_limit: [int](https://docs.python.org/3/builtins/functions.html#int) = 10) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Name every location from its coordinates, deepest polygon first.
`location_code` is never touched and `standard_code` is not stamped.

#### standardize_vocabularies(vocab_dir: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, fuzzy_threshold: [float](https://docs.python.org/3/builtins/functions.html#float) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, \*, registry: VocabularyRegistry | [None](https://docs.python.org/3/builtins/constants.html#None) = None, run_id: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Deprecated public name for `_standardize_vocabularies()`.

#### consolidate_vocabulary(merge_policies: [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)] | [None](https://docs.python.org/3/builtins/constants.html#None) = None, \*, registry: VocabularyRegistry | [None](https://docs.python.org/3/builtins/constants.html#None) = None, run_id: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Merge every dimension in the catalog, not only the packed ones.

#### align_all_foreign_keys(dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Audit fact FKs that name no dimension row, before grouping by them.

#### validate_country_codes() → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Country coverage, per-code counts, and code/name consistency.

#### expand_burden_to_daily(force: [bool](https://docs.python.org/3/builtins/functions.html#bool) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, seed: [int](https://docs.python.org/3/builtins/functions.html#int) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, base_variation: [float](https://docs.python.org/3/builtins/functions.html#float) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, \*, default_population: [float](https://docs.python.org/3/builtins/functions.html#float) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, population_indicator: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, national_allocation: [bool](https://docs.python.org/3/builtins/functions.html#bool) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, population_divisor: [float](https://docs.python.org/3/builtins/functions.html#float) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, rate_scale: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, prefer: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, group_by_level: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, locations: [Iterable](https://docs.python.org/3/library/typing.html#typing.Iterable)[[int](https://docs.python.org/3/builtins/functions.html#int)] | [None](https://docs.python.org/3/builtins/constants.html#None) = None, years: [Iterable](https://docs.python.org/3/library/typing.html#typing.Iterable)[[int](https://docs.python.org/3/builtins/functions.html#int)] | [None](https://docs.python.org/3/builtins/constants.html#None) = None, limit: [int](https://docs.python.org/3/builtins/functions.html#int) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, allow_mixed_grain: [bool](https://docs.python.org/3/builtins/functions.html#bool) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, run_id: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Expand yearly burden into daily cases. See `BurdenExpander.expand`.

#### fix_orphaned_burden_records() → [int](https://docs.python.org/3/builtins/functions.html#int)

Re-point burden rows whose `location_id` names no location.

#### detect_duplicates(tables: [Iterable](https://docs.python.org/3/library/typing.html#typing.Iterable)[[str](https://docs.python.org/3/builtins/stdtypes.html#str)] | [None](https://docs.python.org/3/builtins/constants.html#None) = None, \*, registry: [Any](https://docs.python.org/3/library/typing.html#typing.Any) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, max_groups: [int](https://docs.python.org/3/builtins/functions.html#int) = 50) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Read-only duplicate and conflicting-concept report per dimension.

#### resolve_fact_table_duplicates() → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [int](https://docs.python.org/3/builtins/functions.html#int)]

Collapse in-batch duplicate groups in every fact table, by its spec.

#### normalize_location_classes(\*, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, sample_limit: [int](https://docs.python.org/3/builtins/functions.html#int) = 10) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Split what a row is (location_class) from the tier containing it.

#### consolidate_all(gadm_gpkg: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, country_codes: [List](https://docs.python.org/3/library/typing.html#typing.List)[[str](https://docs.python.org/3/builtins/stdtypes.html#str)] | [None](https://docs.python.org/3/builtins/constants.html#None) = None, dry_run: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, \*, registry: VocabularyRegistry | [None](https://docs.python.org/3/builtins/constants.html#None) = None, run_id: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, name_locations: [bool](https://docs.python.org/3/builtins/functions.html#bool) = True, include_grid_names: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, overwrite_human_names: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, audit_country_geometry: [bool](https://docs.python.org/3/builtins/functions.html#bool) = False, burden_grain: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, burden_prefer: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, burden_rate_scale: [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, burden_national_allocation: [bool](https://docs.python.org/3/builtins/functions.html#bool) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, burden_force: [bool](https://docs.python.org/3/builtins/functions.html#bool) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, burden_enabled: [bool](https://docs.python.org/3/builtins/functions.html#bool) = True) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Run every phase in the one safe order.

#### summarize_locations(\*, registry: [Any](https://docs.python.org/3/library/typing.html#typing.Any) | [None](https://docs.python.org/3/builtins/constants.html#None) = None, sample_limit: [int](https://docs.python.org/3/builtins/functions.html#int) = 5) → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Read-only description of dim_location: coverage, hierarchy, names.

#### close() → [Dict](https://docs.python.org/3/library/typing.html#typing.Dict)[[str](https://docs.python.org/3/builtins/stdtypes.html#str), [Any](https://docs.python.org/3/library/typing.html#typing.Any)]

Drain the pending resolution buffer, record the ledger size, close.
