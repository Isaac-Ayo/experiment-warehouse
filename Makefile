.PHONY: install seed build test docs lint fresh

install:
	pip install -r requirements.txt
	dbt deps

seed:
	dbt seed --full-refresh

build:
	dbt build

test:
	dbt test

docs:
	dbt docs generate && dbt docs serve

lint:
	sqlfluff lint models/

fresh: seed build
	@echo "Rebuilt from seeds."
