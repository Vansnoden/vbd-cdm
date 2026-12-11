Data model
==========

.. _erd:

Entity-relationship diagram
---------------------------

.. figure:: ../../../er_diagram.png
   :align: center
   :width: 100%
   :alt: Entity-relationship diagram of the VBD CDM

   The CDM at a glance. Dimensions are white; facts are grey. Regenerate with
   ``python scripts/generate_er_neo.py``.

Layout
------

The CDM is a **star-schema** warehouse:

* **Conformed dimensions** - shared across many facts.
* **Domain facts** - one per observation family.
* **Bridge and ledger** - ``fact_concept_map`` holds the vocabulary decision
  currently in force; ``fact_resolution_log`` holds the append-only history.

Dimensions
~~~~~~~~~~

.. list-table::
   :header-rows: 1
   :widths: 25 20 55

   * - Table
     - PK
     - Notes
   * - ``dim_time``
     - ``date_id``
     - Pre-populated 1900-01-01 ... 2026-12-31 by ``main.init_dim_time()``.
       ``date_id`` is a ``YYYY-MM-DD`` string so fact joins never cast.
   * - ``dim_location``
     - ``location_id``
     - Autoincrement. ``location_code`` is the natural key and is nullable.
       Carries **two** descriptive attributes that answer different questions:
       ``admin_level`` (which tier contains the row, ``admin0``-``admin3``) and
       ``location_class`` (what the row is: ``boundary``, ``grid``, ``site``,
       ``occurrence``). See :ref:`the location contract <locations>`.
   * - ``dim_source``
     - ``source_code``
     - Provenance. Every fact row carries one. Keyed on the **product**, not
       the file: a product delivered as eight files shares one row.
   * - ``dim_vector``
     - ``vector_code``
     - Species/subspecies. Joined to facts via ``vector_code``.
   * - ``dim_disease``
     - ``disease_code``
     - ICD-10 aligned where possible.
   * - ``dim_insecticide``
     - ``insecticide_code``
     - IRAC group where possible.
   * - ``dim_identification_method``
     - ``method_code``
     - ``'ESTIMATE'`` is the synthetic-method code.
   * - ``dim_resistance_test_type``
     - ``test_type_code``
     - WHO tube, CDC bottle, ...
   * - ``dim_socioeconomic_indicator``
     - ``indicator_code``
     - World Bank indicator codes, e.g. ``SP.POP.TOTL``.
   * - ``dim_vocabulary``, ``dim_concept``
     - ``vocabulary_id`` / ``concept_id``
     - External vocabularies. ``vocabulary_id`` is version-qualified
       (``gadm@4.1``) so two releases of one product coexist.

.. _locations:

The two location attributes
~~~~~~~~~~~~~~~~~~~~~~~~~~~

.. list-table::
   :header-rows: 1
   :widths: 22 30 48

   * - Column
     - Domain
     - Question it answers
   * - ``admin_level``
     - ``admin0`` ``admin1`` ``admin2`` ``admin3``, or ``NULL``
     - Which administrative tier contains this row
   * - ``location_class``
     - ``boundary`` ``grid`` ``site`` ``occurrence``
     - What kind of entity this row is

A raster cell is contained by an admin3 unit, so it carries
``admin_level = 'admin3'`` **and** ``location_class = 'grid'``. It was never
``admin_level = 'grid'``.

Consequences when querying:

* ``WHERE admin_level = 'admin3'`` returns wards, sampling sites and raster
  cells together.
* Counting administrative units requires
  ``WHERE location_class = 'boundary'``.
* Counting raster cells requires ``WHERE location_class = 'grid'``.

Facts
~~~~~

.. list-table::
   :header-rows: 1
   :widths: 33 16 51

   * - Table
     - PK
     - References
   * - ``fact_vector_observation``
     - ``observation_id``
     - ``dim_location``, ``dim_time``, ``dim_vector``, ``dim_source``
   * - ``fact_environment``
     - ``fact_env_id``
     - ``dim_location``, ``dim_time``, ``dim_source``. Long format: one row
       per variable per cell-day.
   * - ``fact_insecticide_resistance``
     - ``resistance_id``
     - ``dim_location``, ``dim_time``, ``dim_vector``, ``dim_insecticide``,
       ``dim_resistance_test_type``, ``dim_source``
   * - ``fact_bionomics``
     - ``bionomics_id``
     - ``dim_location``, ``dim_time``, ``dim_vector``, ``dim_source``
   * - ``fact_disease_case``
     - ``case_id``
     - ``dim_location``, ``dim_time`` (x2: onset, reported), ``dim_disease``,
       ``dim_identification_method``, ``dim_source``
   * - ``fact_disease_burden``
     - ``burden_id``
     - ``dim_location``, ``dim_disease``, ``dim_source``. Yearly; no
       ``dim_time`` join because the grain is a year, not a day.
   * - ``fact_intervention``
     - ``intervention_id``
     - ``dim_location``, ``dim_time`` (x2), ``dim_disease``, ``dim_source``
   * - ``fact_socioeconomic_condition``
     - ``socio_id``
     - ``dim_location``, ``dim_socioeconomic_indicator``, ``dim_source``.
       Yearly.
   * - ``fact_health_facility``
     - ``facility_id``
     - ``dim_location``, ``dim_source``

Bridge and ledger
~~~~~~~~~~~~~~~~~

.. list-table::
   :header-rows: 1
   :widths: 26 20 54

   * - Table
     - Grain
     - Role
   * - ``fact_concept_map``
     - ``(source_table, source_column, source_value)``
     - The decision currently in force. Only ``auto_accepted`` rows with a
       concept appear. Carries the human verdict columns
       ``is_approved`` / ``reviewed_by`` / ``reviewed_at``, which no automated
       writer touches.
   * - ``fact_resolution_log``
     - ``(source_table, source_column, source_value, run_id)``
     - Append-only. Every resolution including ``unresolved`` and
       ``needs_review``. Insert-or-ignore on that key, so a re-run of one run
       id is a no-op and a new run adds a witness.

Natural keys and sentinels
~~~~~~~~~~~~~~~~~~~~~~~~~~

Each fact table's identity is its natural key, declared in
``NATURAL_KEY_CONFIG`` and enforced by a named unique constraint. Read
:doc:`cdm_contract` §3 and §4 for the full list, including the two keys that
contain a nullable column handled by in-batch collapse rather than by a
sentinel.

Full schema
-----------

.. autosummary::
   :toctree: generated
   :nosignatures:

   database.models.DimTime
   database.models.DimLocation
   database.models.DimSource
   database.models.DimVector
   database.models.DimDisease
   database.models.DimInsecticide
   database.models.DimIdentificationMethod
   database.models.DimResistanceTestType
   database.models.DimSocioeconomicIndicator
   database.models.DimVocabulary
   database.models.DimConcept
   database.models.FactVectorObservation
   database.models.FactEnvironment
   database.models.FactInsecticideResistance
   database.models.FactBionomics
   database.models.FactDiseaseCase
   database.models.FactDiseaseBurden
   database.models.FactIntervention
   database.models.FactSocioeconomicCondition
   database.models.FactHealthFacility
   database.models.FactConceptMap
   database.models.ResolutionLog