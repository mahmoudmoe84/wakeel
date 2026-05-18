.PHONY: help install lint format typecheck test test-cov check clean up down logs ps restart db-shell redis-cli qdrant-dashboard reset-data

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
# ============================================================
# Local development stack (docker compose)
# ============================================================

up: ## Start local services (postgres, redis, qdrant) in background
	docker compose up -d
	@echo "✓ Services started. Check with: make ps"

down: ## Stop local services (keeps data)
	docker compose down

logs: ## Tail logs. All services or one: make logs service=postgres
	docker compose logs -f $(service)

ps: ## Show running services and their health
	docker compose ps

restart: ## Restart all services
	docker compose restart

db-shell: ## Open psql shell inside the postgres container
	docker compose exec postgres psql -U wakeel -d wakeel

redis-cli: ## Open redis-cli inside the redis container
	docker compose exec redis redis-cli

qdrant-dashboard: ## Open Qdrant web dashboard in default browser
	@open http://localhost:6333/dashboard

reset-data: ## DESTRUCTIVE — wipe all volumes (postgres, redis, qdrant data)
	docker compose down -v
	@echo "⚠️  All local data deleted. Run 'make up' to start fresh."
