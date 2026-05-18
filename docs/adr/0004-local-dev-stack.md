# ADR-0004: Local Development Stack

- **Status:** Accepted
- **Date:** 2026-05-18
- **Deciders:** Moe

## Context

Wakeel needs three backing services to run: PostgreSQL (relational data),
Redis (cache + arq queue backend), and Qdrant (vector store for RAG).
Before any application code is written, the local development experience
needs to support spinning these up reliably with a single command,
tearing them down cleanly, and persisting data across restarts.

This ADR captures the choices for the local development data plane. It
deliberately does not cover containerization of the application itself —
that decision is deferred to a later ADR (production deployment) since
running the application natively via `uv run` during development is
faster, simpler, and offers better debugging ergonomics than running it
inside a container.

## Decisions

### 1. Orchestration: Docker Compose v2

Docker Compose v2 (the `docker compose` command, distinct from the legacy
`docker-compose` Python tool) is the local orchestration layer. The
`compose.yaml` file at the project root defines all backing services.

**Why:** Compose is the de facto standard for multi-container local
development. It is bundled with Docker Desktop on macOS, available
everywhere, and uses a declarative YAML format that maps cleanly to the
production deployment story.

**Alternatives considered:** minikube/Kubernetes (overkill for three
services on a developer laptop), Podman Compose (less ubiquitous, more
friction on macOS), running services natively via brew (no isolation, no
reproducibility across machines, conflicts with other projects on the same
laptop). Compose is the right scale of tool for this stage.

### 2. Services and version pinning

| Service | Image | Rationale |
|---|---|---|
| PostgreSQL | `postgres:16-alpine` | Postgres 16 is the current stable major release. Alpine variant is ~80MB vs ~400MB for the Debian base. |
| Redis | `redis:7-alpine` | Redis 7 is current stable. Used for caching, session storage, and as the arq worker queue backend. |
| Qdrant | `qdrant/qdrant:latest` | Vector store decision from ADR-0001. Pinned to `latest` initially; will be pinned to a specific version once we're past frequent breaking changes. |

**Pinning strategy:** Postgres and Redis are pinned to major versions
(`16-alpine`, `7-alpine`) rather than full versions or `latest`. Minor
version bumps are pulled automatically and are reliably backwards-
compatible. Major version upgrades require explicit migration and
should not happen by accident.

### 3. Named volumes over bind mounts

Persistent storage for each service uses **named Docker volumes**, not
bind mounts to host directories.

**Rationale:**

- **Performance on macOS:** Docker Desktop on Mac runs containers in a
  Linux VM. Bind mounts cross the VM boundary on every I/O operation,
  measurably slow for write-heavy workloads like a database. Named
  volumes live inside the VM — no boundary crossing, fast writes.
- **Permission handling:** Postgres writes data as UID 999 inside the
  container. Bind mounts on Linux hosts can produce permission errors
  unless the host directory is owned correctly. Named volumes are
  managed by Docker, transparent to host UIDs.
- **Cleanup hygiene:** `docker compose down -v` removes named volumes
  explicitly. Bind mounts require `rm -rf` of host directories, which is
  risky and clutters the project tree.
- **Portability:** Named volumes work identically on any host. Bind
  mount paths might not exist on a teammate's machine.

**Trade-off accepted:** Named volumes are harder to inspect with normal
filesystem tools. Use `docker compose exec` to enter a container and
inspect data, or `docker volume inspect <name>` to find the path on the
host (which is inside the Docker VM on macOS — not directly browsable).
This trade-off is acceptable because database internals are not files a
developer should be poking at manually.

### 4. Healthcheck strategy

Each service that can produce a meaningful readiness signal has a
healthcheck configured:

- **PostgreSQL:** `pg_isready -U $POSTGRES_USER -d $POSTGRES_DB`. The
  postgres image includes `pg_isready`; it returns 0 when postgres can
  accept connections.
- **Redis:** `redis-cli ping`. The redis-cli is bundled in the image and
  returns "PONG" when ready.
- **Qdrant:** No healthcheck. The Qdrant image does not include `curl`
  or `wget`, and writing a robust TCP-only healthcheck inside an Alpine
  container without additional tooling is fragile. Qdrant's restart
  policy handles failure recovery; application-level retries handle the
  startup race window.

Healthchecks enable `depends_on: { condition: service_healthy }` in
future compose configurations (e.g., when the application container is
added in production deployment).

### 5. Environment-driven configuration

Service configuration (ports, credentials, database names) is parameterized
via environment variables read from `.env`:

```yaml
ports:
  - "${POSTGRES_PORT:-5432}:5432"
environment:
  POSTGRES_USER: ${POSTGRES_USER:-wakeel}
```

**Why:** Each developer can override ports if conflicts exist on their
machine (e.g., another postgres already on 5432) without modifying
committed files. The `:-default` syntax provides sensible fallbacks so
the stack works out of the box without `.env` even existing, while still
allowing per-machine overrides.

`.env.example` is committed and documents every variable. `.env` is
gitignored and holds the developer's actual values.

### 6. Pull, don't build

Services use `image:` directives that pull prebuilt official images from
Docker Hub. No `build:` directives, no Dockerfiles for these services.

**Rationale:** Postgres, Redis, and Qdrant are third-party software
maintained by their respective teams. Their official images are tested,
secured, and updated by people who understand their internals far better
than we do. Building these ourselves would mean replicating work that is
already done correctly.

The application itself (Wakeel) will be containerized in a separate
deployment ADR, at which point a Dockerfile and `build:` directive will
appear for the `api` service. Until then, the application runs natively
on the developer's machine via `uv run`, connecting to the dockerized
data plane over `localhost`.

### 7. Makefile interface

Compose interactions are wrapped in Make targets to provide a consistent,
short interface:

| Command | What it does |
|---|---|
| `make up` | Start all services in background |
| `make down` | Stop all services (keeps data) |
| `make logs` | Tail logs from all services |
| `make logs service=postgres` | Tail logs from one service |
| `make ps` | Show service status and health |
| `make restart` | Restart all services |
| `make db-shell` | Open psql shell in postgres |
| `make redis-cli` | Open redis-cli |
| `make qdrant-dashboard` | Open Qdrant web dashboard in browser |
| `make reset-data` | Destructive — wipe all volumes |

This pattern follows ADR-0002's choice of Make as the project's universal
developer interface.

### 8. Observability stack deferred

Langfuse (LLM observability, mentioned in ADR-0001) is intentionally NOT
included in this PR. It will be added in the PR that introduces the first
LLM call. Adding it now would mean running a service we have no traces
to send to.

## Consequences

**Positive:**

- One-command setup (`make up`) brings up the full data plane
- Data persists across container restarts via named volumes
- Native app performance during development — no container build/rebuild loop
- Reproducible across developer machines via committed compose.yaml + `.env.example`
- Clean teardown via `make down -v` or `make reset-data`
- Healthchecks enable robust startup ordering when the application
  container is added later

**Negative:**

- Docker Desktop must be installed and running before `make up` works
- First-time `make up` downloads ~300MB of images (postgres, redis,
  qdrant); subsequent runs are instant from local cache
- Named volume data is not directly browsable from the host filesystem;
  inspecting requires `docker compose exec`
- Qdrant lacks a healthcheck, so the application must handle Qdrant
  startup latency via retries when it first connects

**Mitigations:**

- README will document the Docker Desktop prerequisite
- Image versions are pinned to major versions, preventing surprise
  breakage from automatic minor updates
- Application-side retry logic (using `tenacity`, per ADR-0001) covers
  the Qdrant readiness race window
- `make reset-data` provides a single command to recover from corrupt
  local state

## References

- [Docker Compose specification](https://docs.docker.com/compose/compose-file/)
- [PostgreSQL official image](https://hub.docker.com/_/postgres)
- [Redis official image](https://hub.docker.com/_/redis)
- [Qdrant Docker image](https://qdrant.tech/documentation/quickstart/)
- ADR-0001: Foundational Architecture Decisions
- ADR-0002: Code Quality Tooling
- ADR-0003: CI Strategy with GitHub Actions
