# ADR-0003: CI Strategy with GitHub Actions

- **Status:** Accepted
- **Date:** 2026-05-17
- **Deciders:** Moe

## Context

Following the local code quality gates established in ADR-0002, the project
needs a server-side enforcement layer that runs the same validation on every
push and pull request. The goals are:

1. Catch issues that escape local pre-commit hooks (forgotten installs,
   environment drift, OS-specific bugs, web-UI commits)
2. Provide a status check that branch protection rules can require, making
   the "no broken code on main" policy enforceable rather than aspirational
3. Run on infrastructure identical to where the application will ultimately
   be deployed (Linux), to surface platform-specific issues early

This ADR captures the technology and configuration choices for the CI layer.

## Decisions

### 1. CI provider: GitHub Actions

GitHub Actions is the chosen CI/CD platform for this project.

**Why:** the repository already lives on GitHub. GitHub Actions integrates
natively — workflows are stored alongside code, status checks attach
directly to PRs, and the free tier (unlimited minutes for public repos,
2,000 minutes/month for private) is generous enough for years of development
at this scale.

**Alternatives considered:** CircleCI, BuildKite, Jenkins, and GitLab CI.
All are mature and proven. None offers a meaningful advantage over GitHub
Actions for a GitHub-hosted project, and all introduce friction (external
account, separate auth, separate UI). Picking the platform-native solution
is the right default until a specific reason emerges to switch.

### 2. Runner OS: Ubuntu only

CI runs exclusively on `ubuntu-latest`. No macOS or Windows runners are
included in the matrix.

**Why:** the application is deployed on Linux (Railway runs Linux
containers). Validating on the deployment platform is more valuable than
validating on every developer's local OS. Adding macOS to the matrix would
roughly double CI minute consumption for marginal value (developers run
their pre-commit hooks locally on their actual OS already). Windows is
irrelevant — the project will never run there.

### 3. Python version: 3.12 only

CI runs against Python 3.12 exclusively. No version matrix.

**Why:** Wakeel is a deployed service, not a library. A library that
publishes to PyPI needs to test against every Python version it supports.
A service runs exactly one Python version in production — testing other
versions is wasted work. If the deployment Python version ever changes,
this ADR will be updated and CI will move to the new version.

### 4. Frozen lockfile install: `uv sync --frozen`

Dependencies are installed with `--frozen`, which forbids `uv` from
modifying `uv.lock` during install.

**Why:** the lockfile is the source of truth for what gets deployed. If
a developer adds a dependency locally but forgets to commit the lockfile
update, `--frozen` makes CI fail loudly rather than silently update the
lock during the CI run. This catches "works on my machine because I have
a newer dep version" bugs before they reach main.

### 5. Separate workflow steps per check

The workflow runs lint, format check, typecheck, and tests as **four
separate steps**, not a single `make check` step.

**Why:** when a check fails, GitHub's UI shows the specific failing step
in red. Clicking it goes directly to that step's log. Combining them into
one `make check` step would show only "make check failed" — forcing the
developer to dig through combined output to identify the cause. The
debugging cost outweighs the DRY benefit at this scale.

### 6. Concurrency: cancel in-progress for same ref

The workflow uses a concurrency group keyed by `${{ github.workflow }}-${{
github.ref }}` with `cancel-in-progress: true`.

**Why:** if a developer pushes three commits in rapid succession (common
during iterative development), without this only the latest commit's CI
result matters. Letting the older runs complete burns CI minutes and
pollutes the PR with stale check results. Cancellation saves minutes and
keeps the PR status clean.

### 7. Caching: uv dependencies via lockfile hash

The `astral-sh/setup-uv@v4` action is configured with `enable-cache: true`
and `cache-dependency-glob: "uv.lock"`. This caches the installed Python
packages on GitHub's cache infrastructure, keyed by the hash of `uv.lock`.

**Why:** without caching, every CI run downloads ~60 packages from PyPI
(~60-90 seconds). With caching, when `uv.lock` is unchanged from a previous
run, deps restore in ~5 seconds. The cache invalidates automatically when
`uv.lock` changes — no manual invalidation needed.

### 8. Job timeout: 10 minutes

The job is configured with `timeout-minutes: 10`.

**Why:** runaway jobs (hung processes, infinite loops, broken caching)
silently consume CI minutes until they hit GitHub's hard limit (~6 hours).
A 10-minute timeout is well above the expected CI runtime (currently <2
minutes) and far below the cost-runaway threshold. Adjusted upward later
if real CI runs approach the limit legitimately (e.g., adding integration
tests).

### 9. Triggers: push to main + all pull requests

The workflow triggers on `push` to `main` and on `pull_request` events
targeting `main`. No scheduled runs, no manual dispatch.

**Why:** these two triggers cover every code change. Scheduled runs (e.g.,
nightly) make sense for testing against external dependencies that might
drift (third-party APIs, OS updates), but Wakeel has no such dependencies
yet. Manual dispatch (`workflow_dispatch`) can be added later if a use
case emerges. Until then, simpler is better.

## Consequences

**Positive:**

- Every commit to main and every PR is validated identically, on a clean
  machine, before merge
- Branch protection's "require status checks to pass" rule now has a real
  check to require, making the rule enforceable
- Local-CI parity: `make check` runs the same commands CI runs, so a clean
  local run nearly always means CI will pass
- Caching keeps CI runs fast (~30s after the first run)
- Cost is bounded by job timeout, even in failure modes

**Negative:**

- Initial CI run for any new branch is slower (~90-120s) because the cache
  is cold
- Adding new linting rules or test dependencies requires waiting for the
  CI cache to repopulate on the first run
- Some classes of bugs only manifest on macOS or Windows and would not be
  caught here (acceptable trade-off since production is Linux)

**Mitigations:**

- The local pre-commit layer (ADR-0002) catches most issues before they
  reach CI, so cold-cache runs are rare
- If macOS-specific bugs become a recurring issue (e.g., when adding
  developer tooling that behaves differently across platforms), a separate
  workflow can be added for cross-OS validation without complicating the
  primary CI workflow
- Cache misses are not a correctness issue — they only affect speed

## References

- [GitHub Actions documentation](https://docs.github.com/en/actions)
- [astral-sh/setup-uv action](https://github.com/astral-sh/setup-uv)
- [GitHub Actions billing](https://docs.github.com/en/billing/managing-billing-for-github-actions/about-billing-for-github-actions)
- ADR-0001: Foundational Architecture Decisions
- ADR-0002: Code Quality Tooling
