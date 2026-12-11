# Data model

<a id="erd"></a>

## Entity-relationship diagram

![Entity-relationship diagram of the VBD CDM](../../../er_diagram.png)

## Layout

The CDM is a **star-schema** warehouse:

* **Conformed dimensions** - shared across many facts.
* **Domain facts** - one per observation family.
* **Bridge and ledger** - `fact_concept_map` holds the vocabulary decision
  currently in force; `fact_resolution_log` holds the append-only history.

### Dimensions

| Table                           | PK                             | Notes                                                                                                                                                                                                                                                                                                                                                |
|---------------------------------|--------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `dim_time`                      | `date_id`                      | Pre-populated 1900-01-01 … 2026-12-31 by `main.init_dim_time()`.<br/>`date_id` is a `YYYY-MM-DD` string so fact joins never cast.                                                                                                                                                                                                                    |
| `dim_location`                  | `location_id`                  | Autoincrement. `location_code` is the natural key and is nullable.<br/>Carries **two** descriptive attributes that answer different questions:<br/>`admin_level` (which tier contains the row, `admin0`-`admin3`) and<br/>`location_class` (what the row is: `boundary`, `grid`, `site`,<br/>`occurrence`). See [the location contract](#locations). |
| `dim_source`                    | `source_code`                  | Provenance. Every fact row carries one. Keyed on the **product**, not<br/>the file: a product delivered as eight files shares one row.                                                                                                                                                                                                               |
| `dim_vector`                    | `vector_code`                  | Species/subspecies. Joined to facts via `vector_code`.                                                                                                                                                                                                                                                                                               |
| `dim_disease`                   | `disease_code`                 | ICD-10 aligned where possible.                                                                                                                                                                                                                                                                                                                       |
| `dim_insecticide`               | `insecticide_code`             | IRAC group where possible.                                                                                                                                                                                                                                                                                                                           |
| `dim_identification_method`     | `method_code`                  | `'ESTIMATE'` is the synthetic-method code.                                                                                                                                                                                                                                                                                                           |
| `dim_resistance_test_type`      | `test_type_code`               | WHO tube, CDC bottle, …                                                                                                                                                                                                                                                                                                                              |
| `dim_socioeconomic_indicator`   | `indicator_code`               | World Bank indicator codes, e.g. `SP.POP.TOTL`.                                                                                                                                                                                                                                                                                                      |
| `dim_vocabulary`, `dim_concept` | `vocabulary_id` / `concept_id` | External vocabularies. `vocabulary_id` is version-qualified<br/>(`gadm@4.1`) so two releases of one product coexist.                                                                                                                                                                                                                                 |

<a id="locations"></a>

### The two location attributes

| Column           | Domain                                         | Question it answers                         |
|------------------|------------------------------------------------|---------------------------------------------|
| `admin_level`    | `admin0` `admin1` `admin2` `admin3`, or `NULL` | Which administrative tier contains this row |
| `location_class` | `boundary` `grid` `site` `occurrence`          | What kind of entity this row is             |

A raster cell is contained by an admin3 unit, so it carries
`admin_level = 'admin3'` **and** `location_class = 'grid'`. It was never
`admin_level = 'grid'`.

Consequences when querying:

* `WHERE admin_level = 'admin3'` returns wards, sampling sites and raster
  cells together.
* Counting administrative units requires
  `WHERE location_class = 'boundary'`.
* Counting raster cells requires `WHERE location_class = 'grid'`.

### Facts

| Table                          | PK                | References                                                                                                          |
|--------------------------------|-------------------|---------------------------------------------------------------------------------------------------------------------|
| `fact_vector_observation`      | `observation_id`  | `dim_location`, `dim_time`, `dim_vector`, `dim_source`                                                              |
| `fact_environment`             | `fact_env_id`     | `dim_location`, `dim_time`, `dim_source`. Long format: one row<br/>per variable per cell-day.                       |
| `fact_insecticide_resistance`  | `resistance_id`   | `dim_location`, `dim_time`, `dim_vector`, `dim_insecticide`,<br/>`dim_resistance_test_type`, `dim_source`           |
| `fact_bionomics`               | `bionomics_id`    | `dim_location`, `dim_time`, `dim_vector`, `dim_source`                                                              |
| `fact_disease_case`            | `case_id`         | `dim_location`, `dim_time` (x2: onset, reported), `dim_disease`,<br/>`dim_identification_method`, `dim_source`      |
| `fact_disease_burden`          | `burden_id`       | `dim_location`, `dim_disease`, `dim_source`. Yearly; no<br/>`dim_time` join because the grain is a year, not a day. |
| `fact_intervention`            | `intervention_id` | `dim_location`, `dim_time` (x2), `dim_disease`, `dim_source`                                                        |
| `fact_socioeconomic_condition` | `socio_id`        | `dim_location`, `dim_socioeconomic_indicator`, `dim_source`.<br/>Yearly.                                            |
| `fact_health_facility`         | `facility_id`     | `dim_location`, `dim_source`                                                                                        |

### Bridge and ledger

| Table                 | Grain                                                 | Role                                                                                                                                                                                                              |
|-----------------------|-------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `fact_concept_map`    | `(source_table, source_column, source_value)`         | The decision currently in force. Only `auto_accepted` rows with a<br/>concept appear. Carries the human verdict columns<br/>`is_approved` / `reviewed_by` / `reviewed_at`, which no automated<br/>writer touches. |
| `fact_resolution_log` | `(source_table, source_column, source_value, run_id)` | Append-only. Every resolution including `unresolved` and<br/>`needs_review`. Insert-or-ignore on that key, so a re-run of one run<br/>id is a no-op and a new run adds a witness.                                 |

### Natural keys and sentinels

Each fact table’s identity is its natural key, declared in
`NATURAL_KEY_CONFIG` and enforced by a named unique constraint. Read
[The VBD CDM contract](cdm_contract.md) §3 and §4 for the full list, including the two keys that
contain a nullable column handled by in-batch collapse rather than by a
sentinel.

## Full schema

| [`database.models.DimTime`](generated/database.models.DimTime.md#database.models.DimTime)                                                          | Time dimension table                                                      |
|----------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------|
| [`database.models.DimLocation`](generated/database.models.DimLocation.md#database.models.DimLocation)                                              | Location hierarchy: administrative units, grid cells and sampling places. |
| [`database.models.DimSource`](generated/database.models.DimSource.md#database.models.DimSource)                                                    | Data source provenance                                                    |
| [`database.models.DimVector`](generated/database.models.DimVector.md#database.models.DimVector)                                                    | Vector species/subspecies vocabulary                                      |
| [`database.models.DimDisease`](generated/database.models.DimDisease.md#database.models.DimDisease)                                                 | Disease vocabulary with standard alignment                                |
| [`database.models.DimInsecticide`](generated/database.models.DimInsecticide.md#database.models.DimInsecticide)                                     | Insecticide vocabulary                                                    |
| [`database.models.DimIdentificationMethod`](generated/database.models.DimIdentificationMethod.md#database.models.DimIdentificationMethod)          | Diagnostic method vocabulary                                              |
| [`database.models.DimResistanceTestType`](generated/database.models.DimResistanceTestType.md#database.models.DimResistanceTestType)                | Resistance bioassay type vocabulary                                       |
| [`database.models.DimSocioeconomicIndicator`](generated/database.models.DimSocioeconomicIndicator.md#database.models.DimSocioeconomicIndicator)    | Socioeconomic indicator vocabulary                                        |
| [`database.models.DimVocabulary`](generated/database.models.DimVocabulary.md#database.models.DimVocabulary)                                        | Registry of external vocabularies used for standardization.               |
| [`database.models.DimConcept`](generated/database.models.DimConcept.md#database.models.DimConcept)                                                 | Standard concepts extracted from an external vocabulary.                  |
| [`database.models.FactVectorObservation`](generated/database.models.FactVectorObservation.md#database.models.FactVectorObservation)                |                                                                           |
| [`database.models.FactEnvironment`](generated/database.models.FactEnvironment.md#database.models.FactEnvironment)                                  | Environmental data (temperature, rainfall, etc.) stored in long format    |
| [`database.models.FactInsecticideResistance`](generated/database.models.FactInsecticideResistance.md#database.models.FactInsecticideResistance)    |                                                                           |
| [`database.models.FactBionomics`](generated/database.models.FactBionomics.md#database.models.FactBionomics)                                        |                                                                           |
| [`database.models.FactDiseaseCase`](generated/database.models.FactDiseaseCase.md#database.models.FactDiseaseCase)                                  |                                                                           |
| [`database.models.FactDiseaseBurden`](generated/database.models.FactDiseaseBurden.md#database.models.FactDiseaseBurden)                            |                                                                           |
| [`database.models.FactIntervention`](generated/database.models.FactIntervention.md#database.models.FactIntervention)                               |                                                                           |
| [`database.models.FactSocioeconomicCondition`](generated/database.models.FactSocioeconomicCondition.md#database.models.FactSocioeconomicCondition) |                                                                           |
| [`database.models.FactHealthFacility`](generated/database.models.FactHealthFacility.md#database.models.FactHealthFacility)                         |                                                                           |
| [`database.models.FactConceptMap`](generated/database.models.FactConceptMap.md#database.models.FactConceptMap)                                     | The **current** decision for one raw value, keyed on the source triple.   |
| [`database.models.ResolutionLog`](generated/database.models.ResolutionLog.md#database.models.ResolutionLog)                                        | Append-only ledger of every resolution decision, per run.                 |
