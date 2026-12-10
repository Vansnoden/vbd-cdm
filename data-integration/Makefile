PYTHON ?= python
CONFIG ?= base_config.yaml
DB     ?= vbd_cdm.db
EVAL   ?= outputs/evaluation
GOLD   ?= outputs/evaluation/gold

.PHONY: help env lock migrate run run-dry test coverage evaluate inputs digest \
        digest-twice gold-export gold-score golden er archive clean distclean

help:  ## list targets
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-14s %s\n", $$1, $$2}'

env:  ## create the conda environment from environment.yml
	conda env create -f environment.yml || conda env update -f environment.yml

lock:  ## freeze the installed versions into requirements.lock
	$(PYTHON) -m pip freeze --exclude-editable > requirements.lock

migrate:  ## apply the schema migrations
	alembic upgrade head

run:  ## full pipeline: ingest, consolidate, summarise
	$(PYTHON) main.py --config $(CONFIG)

run-dry:  ## exercise every step without writing a row
	$(PYTHON) main.py --config $(CONFIG) --dry-run

test:  ## run the test suite
	$(PYTHON) -m pytest -q

coverage:  ## run the tests with line coverage
	$(PYTHON) -m pytest -q --cov --cov-report=term-missing

inputs:  ## verify data/inputs.csv and record any missing SHA-256
	$(PYTHON) scripts/check_inputs.py --write

evaluate:  ## run C01-C18 and write the evaluation reports
	$(PYTHON) scripts/evaluate.py check --out $(EVAL)

digest:  ## print the CDM content digest
	$(PYTHON) scripts/evaluate.py digest --out $(EVAL)/digest.json

digest-twice:  ## build twice from empty and compare the digests
	rm -f $(DB) $(DB)-wal $(DB)-shm
	$(PYTHON) main.py --config $(CONFIG)
	$(PYTHON) scripts/evaluate.py digest --out $(EVAL)/digest_a.json
	mv $(DB) $(DB).run1
	$(PYTHON) main.py --config $(CONFIG)
	$(PYTHON) scripts/evaluate.py digest --out $(EVAL)/digest_b.json
	$(PYTHON) scripts/evaluate.py compare --a $(EVAL)/digest_a.json --b $(EVAL)/digest_b.json

gold-export:  ## sample governed values into labelling CSVs
	$(PYTHON) scripts/evaluate.py gold-export --out $(GOLD)

gold-score:  ## score the labelled CSVs
	$(PYTHON) scripts/evaluate.py gold-score --dir $(GOLD)

golden:  ## regenerate the golden snapshot from the current database
	$(PYTHON) scripts/snapshot_golden.py --db-path $(DB)

er:  ## render the publication ER diagram
	$(PYTHON) scripts/generate_er_neo.py

archive:  ## bundle the submission artefacts under paper/
	$(PYTHON) scripts/archive_submission.py --config $(CONFIG) --out paper

clean:
	rm -rf .pytest_cache .coverage htmlcov $(EVAL)/*.json $(EVAL)/*.md

distclean: clean
	rm -f $(DB) $(DB)-wal $(DB)-shm $(DB).run1