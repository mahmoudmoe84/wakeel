.PHONY: help install lint format typecheck test test-cov check clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

install: ## Install dependencies and pre-commit hooks
	uv sync
	uv run pre-commit install

lint: ## Run linter (no fixes)
	uv run ruff check .

format: ## Format code and apply auto-fixes
	uv run ruff format .
	uv run ruff check --fix .

typecheck: ## Run mypy strict
	uv run mypy src tests

test: ## Run pytest
	uv run pytest

test-cov: ## Run pytest with coverage
	uv run pytest --cov=src/wakeel --cov-report=term-missing --cov-report=html

check: lint typecheck test ## Run all checks (lint, typecheck, test)

clean: ## Clean build artifacts and caches
	rm -rf .ruff_cache .mypy_cache .pytest_cache htmlcov .coverage
	find . -type d -name __pycache__ -exec rm -rf {} +
