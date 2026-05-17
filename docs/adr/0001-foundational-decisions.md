# ADR-0001: Foundational Architecture Decisions

- **Status:** Accepted
- **Date:** 2026-05-17
- **Deciders:** Moe

## Context

Wakeel is an AI receptionist platform for Arabic-speaking SMBs in the GCC. It
handles inbound customer conversations across multiple channels (starting with
WhatsApp), in Arabic + English, with multi-tenant isolation and vertical-pack
configurability.

This ADR captures the foundational technology and architecture choices for v0.
Subsequent significant decisions will be captured in their own ADRs and may
supersede entries here.

## Decisions

### 1. Architecture pattern: Ports & Adapters

The `core/` layer holds domain models, ports (Protocols), use cases, and
policies. It has zero awareness of frameworks, databases, or external APIs.
The `adapters/` layer implements ports for specific technologies (WhatsApp,
Anthropic, Qdrant, Postgres, etc.).

The filesystem structure is built **incrementally**: directories are created
only when their first file is added, not as empty scaffolding upfront. The
architecture is documented here; the filesystem follows the code.

**Rationale:** Forces clean dependency direction, makes testing trivial, allows
swapping providers without touching business logic. Incremental folder creation
avoids the over-engineering trap of empty scaffolding.

### 2. LLM provider: Anthropic Claude

- **Haiku 4.5** for routing, intent classification, language detection, simple
  FAQ matching
- **Sonnet 4.6** for main conversation, tool selection, complex booking flows,
  escalation decisions
- Prompt caching enabled aggressively (system prompts + vertical configs + KB
  context)
- Wrapped behind `LLMPort` Protocol for future provider-agnosticism

**Rationale:** Strongest tool-use reliability, aggressive prompt caching
economics (90% off cached inputs), team familiarity, two-tier routing keeps
unit costs predictable.

### 3. Vector store: Qdrant (self-hosted on Railway)

Hybrid search (BM25 + dense vectors) native, multi-tenant collections, async
Python client.

**Rationale:** Hybrid search is critical for Arabic dialect retrieval where
dense embeddings alone underperform. Better production maturity than ChromaDB.
Less custom code than pgvector + manual BM25.

### 4. Background workers: arq (Redis-backed)

**Rationale:** Async-native, lightweight, modern, Pydantic-friendly, matches
the async FastAPI stack. Celery's strengths (battle-tested sync workers) don't
apply here.

### 5. Database: PostgreSQL + async SQLAlchemy 2.0 + Alembic

Domain models (Pydantic v2) are separate from persistence models (SQLAlchemy).
Repository pattern handles translation between them.

**Rationale:** Ports & Adapters purity. Domain stays framework-free. Repository
pattern enforces tenant isolation at the persistence boundary.

### 6. Auth: JWT (access + refresh) + API keys

- `python-jose[cryptography]` for JWT signing/verification
- `passlib[bcrypt]` for password hashing
- Access token: 15 min. Refresh token: 7 days.
- Separate API keys for system-to-system (webhook callbacks, integrations) —
  stored hashed, never plaintext

**Rationale:** Standard pattern, built from primitives for learning depth, not
library shortcut.

### 7. Channel (v0): WhatsApp via Meta Cloud API

Voice (Vapi/Retell) deferred to v0.2. Web chat deferred to v0.2.

### 8. Languages (v0): Arabic + English

Automatic language detection via Haiku 4.5. Conversation can switch languages
mid-flow without user action.

### 9. Multi-tenancy: Row-level isolation

Every tenant-scoped entity has a `tenant_id` column. Every repository method
requires `tenant_id`. Enforced via dependency injection at the request layer.

### 10. Deployment: Railway

Services: api, worker, postgres, redis, qdrant. Staging and production
environments isolated.

### 11. Observability: Langfuse (self-hosted) + Sentry + BetterStack

- Langfuse: LLM trace observability (every prompt, tool call, cost per
  conversation)
- Sentry: application error tracking
- BetterStack: uptime monitoring + status page

### 12. CI/CD: GitHub Actions

Matrix builds, parallel test execution, cached uv dependencies.

### 13. Project structure: src layout

`src/wakeel/...` not `wakeel/...` at root. Prevents import shadowing, forces
editable install to behave like the real install.

## Consequences

**Positive:**

- Clean separation of concerns from day one
- Provider-agnostic LLM, vector store, and channel layers
- Testable at every layer (mocks for ports are trivial)
- Multi-tenancy enforced architecturally, not by convention
- Cost predictability via two-tier model routing + aggressive prompt caching
- Portfolio-quality codebase

**Negative:**

- More upfront code than a "framework-first" approach
- Steeper learning curve (Ports & Adapters + DDD-lite for a solo developer)
- More moving parts to deploy (Postgres + Redis + Qdrant + API + worker)
- Higher cognitive load when navigating the codebase

**Mitigations:**

- Each architectural pattern adopted will be documented in its own ADR
- Adapters are added only when needed (YAGNI within the architecture)
- Folder structure is built incrementally with first use, not as upfront
  scaffolding
- Local dev stack is one-command via docker-compose (see PR #4)

## References

- [Cockburn, "Hexagonal Architecture" (2005)](https://alistair.cockburn.us/hexagonal-architecture/)
- [Nygard, "Documenting Architecture Decisions" (2011)](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions)
- [Anthropic API pricing](https://docs.claude.com/en/docs/about-claude/pricing)
- [Qdrant documentation](https://qdrant.tech/documentation/)
