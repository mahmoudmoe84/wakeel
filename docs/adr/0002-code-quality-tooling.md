# ADR-0002: Code Quality Tooling

- **Status:** Accepted
- **Date:** 2026-05-17
- **Deciders:** Moe

## Context

Following the foundational decisions in ADR-0001, the project needs a code
quality enforcement layer in place before any business logic is written.
Adding strict linting, formatting, and type-checking to an existing codebase
is expensive because it surfaces thousands of pre-existing issues that must
be fixed before the gates can be merged. Adding them to an empty codebase
means every line written from day one is already clean.

This ADR captures the choice of tools and the rationale for adopting strict
configurations from the outset.

## Decisions

### 1. Ruff for linting and formatting

Ruff is a Rust-based linter and formatter that replaces black, flake8, isort,
pyupgrade, pydocstyle, and several other tools with a single binary. It is
roughly 100x faster than the legacy tooling it replaces.

**Configuration:** strict ruleset enabled — pycodestyle (`E`, `W`), pyflakes
(`F`), isort (`I`), bugbear (`B`), comprehensions (`C4`), pyupgrade (`UP`),
naming (`N`), simplify (`SIM`), type-checking (`TCH`), security (`S`), async
(`ASYNC`), pytest (`PT`), return (`RET`), unused-args (`ARG`), pathlib
(`PTH`), commented-code (`ERA`), pylint subset (`PL`), and ruff-specific
rules (`RUF`).

**Ignored rules:** `E501` (line-too-long — the formatter handles wrapping)
and `PLR0913` (too many arguments — FastAPI dependency injection produces
many arguments by design).

**Per-file overrides:** tests can use assertions (`S101`), unused arguments
(`ARG`), and magic values (`PLR2004`). These restrictions are valuable in
production code but pedantic in tests, where bare asserts and inline numbers
are normal.

**Alternatives considered:** the legacy `black + flake8 + isort + pyupgrade`
combination still works, but requires three to five separate tools, three to
five configs, and is 50–100x slower. Picking Ruff trades a small amount of
tool maturity for significant simplicity and speed.

### 2. Mypy strict mode with the Pydantic plugin

Static type checking is enabled in strict mode (`strict = true`), which
activates every individual strictness flag (`disallow_untyped_defs`,
`no_implicit_optional`, `warn_return_any`, `strict_equality`, etc.). The
Pydantic mypy plugin is required because Pydantic generates classes
dynamically; without it, mypy emits false positives on every `BaseModel`
subclass.

**Why strict from day one:** retrofitting strict mypy onto an existing
codebase is brutal — every untyped function becomes an error and forces a
multi-day fix. Adopting strict mode before line one is written means every
function ships with type annotations as a habit, not as a retrofit.

**Override for tests:** `disallow_untyped_defs` is relaxed in `tests/*`
because test functions are usually self-documenting and forcing return-type
annotations on every test is busywork.

**Alternatives considered:** Pyright (Microsoft's checker — faster, but
weaker pre-commit ecosystem integration) and no checking at all (the default
for many Python projects, but a known source of preventable bugs that surface
in production).

### 3. Pre-commit framework for hook orchestration

Pre-commit is a language-agnostic hook framework that runs validation scripts
before every `git commit`. If any hook fails, the commit is blocked.

**Why we use it:** trust does not scale. The discipline of always running
`make check` before committing depends on the developer remembering. Hooks
make it automatic and unforgettable.

**How it works:** pre-commit clones each hook repository into
`~/.cache/pre-commit/` and runs each hook in an isolated environment. This
keeps hook versions reproducible across machines (every developer who clones
this repo gets identical hook versions) and isolates them from the project's
own dependencies (no version conflicts).

### 4. Specific pre-commit hook choices

| Hook | Purpose |
|---|---|
| `trailing-whitespace`, `end-of-file-fixer`, `mixed-line-ending` | File hygiene — prevents noisy diffs from invisible character drift |
| `check-yaml`, `check-toml` | Catch syntax errors in config files before they reach CI |
| `check-merge-conflict` | Prevent committing `<<<<<<<` markers left from a bad merge |
| `check-added-large-files` (500KB cap) | Prevent accidentally committing binaries, datasets, or videos |
| `detect-private-key` | Catch accidentally committed SSH keys, SSL certs, PGP keys |
| `ruff`, `ruff-format` | Apply the lint and format rules from decision 1 |
| `mypy --strict` | Apply the type-check rules from decision 2 |
| `gitleaks` | Scan for committed API keys, tokens, AWS credentials. Last line of defense against committing the Anthropic API key or any other secret |

### 5. Makefile for the developer interface

A Makefile at the project root defines `make install`, `make lint`,
`make format`, `make typecheck`, `make test`, `make test-cov`, `make check`,
and `make clean`. This provides a single, universal interface for the entire
development workflow.

**Why Make in 2026:** Make has been ubiquitous for 50 years. Every developer
on every platform knows what `make install` does. The cost of adopting it is
near zero (one file, no extra installation on macOS or Linux).

**Alternatives considered:** `just` (Justfile) is a modern alternative with
nicer syntax (no tab-vs-space pitfalls). It is a valid choice — switching
later is one `brew install just` away. Make was selected for ubiquity; if
pain accrues over time, the switch is cheap.

### 6. Dev vs runtime dependency separation

All quality tools (pre-commit, ruff, mypy, pytest) are installed via
`uv add --dev`, placing them in `[dependency-groups].dev` in `pyproject.toml`
rather than `[project].dependencies`. Production deployments run
`uv sync --no-dev`, which excludes these tools entirely.

**Rationale:** smaller Docker images, faster CI deploys, smaller production
attack surface, and clearer signaling of which packages the running
application actually needs versus which are developer-only tooling.

### 7. Strict configurations from day one

The unifying philosophy across all tools is: enable strictness now while
the codebase is empty, not later when it is large. Pain now is cheap (zero
existing code to refactor); pain later is expensive (every line written
without checks is a candidate for violation, and retrofitting is multi-day
work).

## Consequences

**Positive:**

- Every line of code written from this point onward is type-checked, linted,
  formatted, and scanned for secrets automatically before reaching the repo
- New contributors get identical tooling automatically via `make install`
- Commits with formatting drift, type errors, or accidentally committed
  secrets are blocked at the local level before they reach a PR
- The full development workflow is documented in one place (Makefile) and
  configured in two files (`pyproject.toml` + `.pre-commit-config.yaml`)
- Production Docker images stay lean because dev tools are excluded by
  the `--dev` separation

**Negative:**

- Initial setup adds approximately five files and ~150 lines of configuration
  before any business code is written
- Pre-commit hooks add seconds to each commit (typically 2–10s for a normal
  commit, longer on first run because of cache initialization)
- Strict mypy will occasionally flag patterns that are correct but hard to
  express in the type system; these require explicit `# type: ignore`
  comments with justification
- Tool versions in `.venv` and `~/.cache/pre-commit/` can drift if
  `pre-commit autoupdate` is not run periodically
- Tabs-vs-spaces pitfall in Makefile editing — some editors silently convert
  tabs to spaces, which breaks Make parsing

**Mitigations:**

- Run `pre-commit autoupdate` monthly to keep hook versions current
- When `# type: ignore` is unavoidable, always include a comment explaining
  why (e.g., `# type: ignore[arg-type]  # SQLAlchemy column types defeat mypy`)
- CI in PR #3 will run the same `make check` command — local and CI gates
  use identical validation, so passing locally guarantees passing in CI
- VS Code project settings will pin Makefile editing to real tab characters;
  alternative editors will be documented in CONTRIBUTING.md when added

## References

- [Ruff documentation](https://docs.astral.sh/ruff/)
- [Mypy strict mode](https://mypy.readthedocs.io/en/stable/command_line.html#cmdoption-mypy-strict)
- [Pre-commit framework](https://pre-commit.com/)
- [Gitleaks](https://github.com/gitleaks/gitleaks)
- [Make documentation](https://www.gnu.org/software/make/manual/make.html)
- ADR-0001: Foundational Architecture Decisions
