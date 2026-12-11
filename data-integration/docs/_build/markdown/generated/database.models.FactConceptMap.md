# database.models.FactConceptMap

### *class* database.models.FactConceptMap(\*\*kwargs)

Bases: `Base`

The **current** decision for one raw value, keyed on the source triple.

#### \_\_init_\_(\*\*kwargs)

A simple constructor that allows initialization from kwargs.

Sets attributes on the constructed instance using the names and
values in `kwargs`.

Only keys that are present as
attributes of the instance’s class are allowed. These could be,
for example, any mapped columns or relationships.

### Methods

| [`__init__`](#id0)(\*\*kwargs)   | A simple constructor that allows initialization from kwargs.   |
|----------------------------------|----------------------------------------------------------------|

### Attributes

| [`concept_code`](#database.models.FactConceptMap.concept_code)             |    |
|----------------------------------------------------------------------------|----|
| [`decision`](#database.models.FactConceptMap.decision)                     |    |
| [`is_approved`](#database.models.FactConceptMap.is_approved)               |    |
| [`last_run_id`](#database.models.FactConceptMap.last_run_id)               |    |
| [`map_id`](#database.models.FactConceptMap.map_id)                         |    |
| [`mapped_at`](#database.models.FactConceptMap.mapped_at)                   |    |
| [`match_method`](#database.models.FactConceptMap.match_method)             |    |
| [`match_score`](#database.models.FactConceptMap.match_score)               |    |
| `metadata`                                                                 |    |
| `registry`                                                                 |    |
| [`resolver_version`](#database.models.FactConceptMap.resolver_version)     |    |
| [`reviewed_at`](#database.models.FactConceptMap.reviewed_at)               |    |
| [`reviewed_by`](#database.models.FactConceptMap.reviewed_by)               |    |
| [`source_column`](#database.models.FactConceptMap.source_column)           |    |
| [`source_table`](#database.models.FactConceptMap.source_table)             |    |
| [`source_value`](#database.models.FactConceptMap.source_value)             |    |
| [`vocabulary_id`](#database.models.FactConceptMap.vocabulary_id)           |    |
| [`vocabulary_version`](#database.models.FactConceptMap.vocabulary_version) |    |

#### map_id

#### source_table

#### source_column

#### source_value

#### vocabulary_id

#### concept_code

#### match_method

#### match_score

#### decision

#### vocabulary_version

#### resolver_version

#### last_run_id

#### is_approved

#### reviewed_by

#### reviewed_at

#### mapped_at

#### \_\_init_\_(\*\*kwargs)

A simple constructor that allows initialization from kwargs.

Sets attributes on the constructed instance using the names and
values in `kwargs`.

Only keys that are present as
attributes of the instance’s class are allowed. These could be,
for example, any mapped columns or relationships.
