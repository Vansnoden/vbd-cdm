# database.models.ResolutionLog

### *class* database.models.ResolutionLog(\*\*kwargs)

Bases: `Base`

Append-only ledger of every resolution decision, per run.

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

| [`candidates`](#database.models.ResolutionLog.candidates)                 |    |
|---------------------------------------------------------------------------|----|
| [`concept_code`](#database.models.ResolutionLog.concept_code)             |    |
| [`decision`](#database.models.ResolutionLog.decision)                     |    |
| [`log_id`](#database.models.ResolutionLog.log_id)                         |    |
| [`match_method`](#database.models.ResolutionLog.match_method)             |    |
| [`match_score`](#database.models.ResolutionLog.match_score)               |    |
| `metadata`                                                                |    |
| `registry`                                                                |    |
| [`resolved_at`](#database.models.ResolutionLog.resolved_at)               |    |
| [`resolver_version`](#database.models.ResolutionLog.resolver_version)     |    |
| [`run_id`](#database.models.ResolutionLog.run_id)                         |    |
| [`source_column`](#database.models.ResolutionLog.source_column)           |    |
| [`source_table`](#database.models.ResolutionLog.source_table)             |    |
| [`source_value`](#database.models.ResolutionLog.source_value)             |    |
| [`vocabulary_id`](#database.models.ResolutionLog.vocabulary_id)           |    |
| [`vocabulary_version`](#database.models.ResolutionLog.vocabulary_version) |    |

#### log_id

#### source_table

#### source_column

#### source_value

#### vocabulary_id

#### vocabulary_version

#### concept_code

#### match_method

#### match_score

#### decision

#### candidates

#### resolver_version

#### run_id

#### resolved_at

#### \_\_init_\_(\*\*kwargs)

A simple constructor that allows initialization from kwargs.

Sets attributes on the constructed instance using the names and
values in `kwargs`.

Only keys that are present as
attributes of the instance’s class are allowed. These could be,
for example, any mapped columns or relationships.
