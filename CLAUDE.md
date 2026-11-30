# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository. `AGENTS.md` at the repo root is a symlink to this file, so pi / codex sessions on this repo see the same context (loaded once — context-file loaders dedupe by resolved path).

## Read first

Before changing code, read [`VISION.md`](VISION.md) — what Metis is, the
rules we hold to, and what we explicitly **won't build**. Most of the
guardrails (no second agent backend, no CLI-as-connector, no Rails-side
MCP runtime, no polymorphic owner, no SPA, no per-user provider keys)
are inverses of temptations already present in this codebase. Honor
them, or argue them on a PR — don't drift into them.

## Overview

Metis is a Rails 8.1 web app (Ruby 4.0.10, PostgreSQL) that puts a chat UI in
front of an agent harness. v1 ships the **pi** backend, driven via the
`pi-agent-rb` gem. Hotwire (Turbo + Stimulus, importmap, Tailwind) renders the
live streaming chat; Devise handles auth. The app is PWA-installable
(`rails/pwa` manifest + service-worker routes) and carries Hotwire Native
groundwork for the iOS app: `hotwire_native_app?` toggles a `hotwire-native`
body class, `Hotwire::PathConfigurationsController` serves the native path
config, and `Users::NativeAuthController#google` accepts the iOS app's
natively-obtained Google ID token.

## Commands

- `bin/dev` — run the app (Puma + Tailwind watch via foreman, port 3000)
- `bin/setup` — install deps, prepare the database
- `bin/rails test` — full test suite (Minitest)
- `bin/rails test test/services/agent/adapters/pi_test.rb:42` — single test by file:line
- `bin/rubocop` — lint (rubocop-rails-omakase house style)
- `bin/ci` — full CI pipeline: rubocop, bundler-audit, importmap audit, brakeman, tests, seed replant
- `bin/brakeman` / `bin/bundler-audit` — security scans
- `bin/rails metis:doctor` — configuration checklist: each subsystem (email, providers, runtime, storage, …) reported as configured / missing / defaulted, exit 1 on missing required config

Run `bin/rubocop` and the relevant tests before committing.

## Critical dependency

The [`pi-agent-rb`](https://github.com/chagel/pi-agent-rb) gem drives
`pi --mode rpc` and is the only way the app talks to the pi agent.
It comes from rubygems via the `Gemfile` — no sibling checkout needed.

Active Record encryption is used for `Message#content` and `Message#reasoning`,
so encryption keys must be present in Rails credentials for any environment
that touches that model (including tests).

## Architecture

### The Agent service layer (`app/services/agent/`)

This is the core of the app. Metis runs on a single agent harness —
pi. The Agent layer separates two concerns:

1. **`Agent::Adapters`** — *the agent*. `Adapters.for(conversation)` builds
   the `Pi` adapter, which drives pi and translates its native event
   stream. `#stream(input)` yields events. This layer decouples the chat
   UI from pi's wire protocol; it is not a multi-backend seam.
2. **`Agent::Runtime`** — *where* the agent runs. `Runtime::Local` runs pi
   as a local subprocess, `Runtime::Docker` in a container, `Runtime::E2b`
   in an isolated microVM, `Runtime::Daytona` in a Daytona elastic sandbox,
   `Runtime::Microsandbox` in a self-hosted libkrun microVM (in-process via
   the optional `microsandbox-rb` gem — no daemon).
   **`Runtime::Local` is not a security boundary** — pi has shell access.
   In production the `docker` runtime runs under **gVisor** (`runsc`, set by
   `METIS_DOCKER_RUNTIME`) as Docker-in-Docker from the containerized `job`
   worker on a single host; see `docs/coding-runtime.md`.

pi's native events are translated into **`Agent::UiEvent`**, a canonical
vocabulary (`text_delta`, `tool_call_started`, `turn_finished`, …) that
keeps the chat UI decoupled from pi's protocol. `UiEvent#native_ref`
keeps the raw payload for native view helpers.

### Request → response flow

(For the full turn-flow diagram, see `docs/architecture.md`.)

1. `ConversationTurn.start` is the single place a turn is born — it creates a
   `user` message and a `pending` `assistant` message, then enqueues `ChatJob`.
   The composer (`MessagesController` via the `Composing` concern), the
   workflow engine, and the from-chat workflow handoff (`Agent::WorkflowHandoff`,
   via the agent's `metis_start_workflow` tool) all go through it.
2. `ChatJob#perform` runs one turn: it gets the adapter, calls `#stream`, and
   for each `UiEvent` hands it to `ChatBroadcaster` while buffering text.
3. `ChatBroadcaster` maps each `UiEvent` to a Turbo Stream broadcast on the
   conversation's stream.
4. When the turn settles, `ChatJob` calls `WorkflowRun.signal_turn_finished`
   — a no-op for a normal chat, a re-enqueue of `WorkflowAdvanceJob` when a
   workflow run drives the conversation.

**Division of labor:** `ChatJob` owns *persistence* (writing the final message
content + `streaming_status`); `ChatBroadcaster` owns the *live DOM*. Keep
these separate.

### Observability

Every finished turn persists its usage onto the assistant `Message`
(`input_tokens`, `output_tokens`, `cache_read_tokens`, `cost` USD,
`model_key`) — cost and model come straight from pi's `get_session_stats`
RPC, so Metis prices nothing itself. Optionally each turn is also exported as
an OpenTelemetry span to Langfuse (or any OTLP backend) via
`Observability::LangfuseTrace`, recorded from `ChatJob` after the turn. The
two layers are independent; OTLP export is off unless configured. See
`docs/observability.md`.

### Session continuity & storage

pi keeps a conversation's state in a scope directory (`Agent::Workspace`):
`sessions/` (its transcript), `workspace/` (its working files), and
`workspace/uploads/` (staged user uploads). How that scope survives between
turns is a **per-runtime concern** — see `docs/session-persistence.md`:

- `Runtime::Local` keeps the scope in a persistent host directory and
  relies on pi's own `--continue`.
- `Runtime::Docker` bind-mounts a persistent host directory into a
  disposable `--rm` container; the host filesystem is the durable source.
  That host root is a reclaimable hot cache: `EvictDockerWorkspacesJob`
  warm-evicts idle scopes' `workspace/` (keeping `sessions/`, so pi still
  `--continue`s — for both bind-mount runtimes, see `Runtime::Microsandbox`
  below) and `Agent::Identity` warns the next turn its files are
  gone; destroying a conversation removes the whole scope via
  `CleanupPersistentWorkspaceJob`.
- `Runtime::E2b` uses E2B's native `pause`/`resume` by sandbox id —
  first turn creates and pauses, later turns resume the same microVM.
  `EvictPausedSandboxesJob` reaps long-idle sandboxes.
- `Runtime::Daytona` uses Daytona's `stop`/`start` by sandbox id (the
  pause/resume analog). Idle sandboxes are reaped by Daytona's native
  auto-stop/archive/delete intervals, set at create — no metis cron. The
  community SDK is a fork (`chagel/daytona-sdk`) that adds session stdin +
  follow-logs streaming; `DaytonaTransport` drives `pi --mode rpc` over a
  Daytona session.
- `Runtime::Microsandbox` bind-mounts a persistent host directory into a
  disposable libkrun microVM (fresh each turn, `ephemeral`) — the Docker
  persistence shape at VM-grade isolation, self-hosted and in-process;
  `MicrosandboxTransport` drives `pi --mode rpc` over `exec_stream`. Same
  host root, so the same hot-cache eviction applies —
  `EvictDockerWorkspacesJob` scans `Conversation.host_workspace_evictable`,
  which spans both bind-mount runtimes.

There is **no archive**. `Agent::SessionArchive` was removed (commits
`349a0cb`, `c08eb79`); don't reintroduce a tar-to-Active-Storage path.

When a sandbox is reaped its working tree and pi transcript are gone, but the
`Message` history is not: if pi has no session to `--continue`, `Agent::Identity`
replays `Conversation#replayable_history` into `AGENTS.md` so the next turn
recovers prior context.

Per-turn projected inputs — `workspace/uploads/` (from `Message`
attachments), the rendered `workspace/.pi/mcp.json`, the rendered
`workspace/AGENTS.md` (per-turn boot identity, see `docs/agent-identity.md`),
and the repo's `.pi/skills/` tree copied into `workspace/.pi/skills/` (pi
auto-discovers skills there) — are re-staged each turn even on a resumed
sandbox, so they never become durable state. Pause/restage failures are logged, never raised — a
storage failure must not crash a turn the user already saw stream.

### Credentials

pi's `--provider` / `--model` come from the conversation's `settings` (jsonb),
filled when the conversation is created: the composer's pick, else the user's
`preferred_model`, else the catalog default a superuser marks on the Models
page (`LlmModel#deployment_default`). There is no model env var. The `--api-key` is the
per-provider deployment key in `config.x.agent.api_keys` — env var names mirror
pi's own conventions (https://pi.dev/docs/latest/providers): `ANTHROPIC_API_KEY`,
`OPENAI_API_KEY`, `GEMINI_API_KEY` (note: not `GOOGLE_API_KEY` — pi's name),
`DEEPSEEK_API_KEY`, `XAI_API_KEY`, `GROQ_API_KEY`, etc. Provider API keys are a
shared, deployment-level resource — there are no per-user keys. All unset → pi
uses its own config. Full env-var table in `docs/configuration.md`;
production deploys (Kamal, `deploy.yml` + `.kamal/secrets`) in
`docs/deployment.md`.

### Email

Transactional email (invitations, password reset) goes out through the
transport `METIS_MAIL_DELIVERY` names — production defaults to `smtp`
(`Delivery::SmtpSettings.from_env` builds `smtp_settings` from `SMTP_*`
env vars), development to `test`; `cloudflare` selects the
`Delivery::Cloudflare` REST client. Sends run through `MailDeliveryJob`,
which retries transient failures. Like provider keys, mail credentials
are deployment-level ENV — never per-user. See
`docs/configuration.md#email--account-access`.

### Connectors (MCP)

The agent reaches external systems (GitHub, Google, Linear, …) through
**MCP servers**, connected by pi's built-in MCP support (pi ≥ 1.0) from a
per-turn `.pi/mcp.json` — not loaded by Rails. See `docs/connectors.md` (and `docs/mcp-oauth-connectors.md` for
the OAuth/DCR flow).

- `Connector` + `ConnectorCredential` + `OauthGrant` model the
  per-team-and-user authorization state; `ConnectorsController` is the
  install/auth UI.
- `Agent::McpConfig` renders a `.pi/mcp.json` per turn into the workspace
  from the team's enabled connectors. It is a projected input, never
  durable. When the deployment is GitHub-App-auth configured and an admin
  enables it on the team's github connector (`bot_enabled`,
  `bot_installation_id` — a per-team installation picker),
  `GithubApp::BotServer` adds a second `github_bot` server to it, bearing a
  minted installation token so the agent can act as `<slug>[bot]` (used by
  the reviewing-code skill to post PR reviews). Off by default — the token
  is installation-wide.
- OAuth flows live under `app/services/oauth_broker/`,
  `omniauth_connector.rb`, and the per-provider apps
  (`{github,google,linear}_app/`). Provider API keys for the LLM are
  separate from connector OAuth tokens — don't conflate them.

MCP (vs. pi's recommended skill+CLI path) is a load-bearing decision
documented in `docs/connectors.md` and `VISION.md`. Don't replace it with
CLI wrappers. `pi-mcp-adapter` is gone: an installed copy registers `/mcp`
and replaces pi's built-in support, hiding `.pi/mcp.json` — `bin/setup`
removes it.

### Skills

Skills are pi's native unit of recallable know-how (a `SKILL.md` + files,
auto-discovered from cwd). Metis layers two sources into
`workspace/.pi/skills/` per turn — the repo's versioned `.pi/skills/`
(`Agent::RepoSkills`) and the team's DB-authored `Skill` rows
(`belongs_to :team`), the latter installable from GitHub via
`Agent::SkillImporter` / `Agent::SkillMarketplace` and the
`/settings/skills` UI. Like uploads and `.pi/mcp.json`, this tree is a
projected input — rewritten each turn, never durable. See `docs/skills.md`.

### Workflows & the local bridge

A `Workflow` (team-owned, jsonb `steps`) launches a `WorkflowRun` — one
backing `Conversation`, one `Task` per step. A run **requires a project**:
`WorkflowRun.start` takes `project:` and raises without one, and a project
with active runs can't be deleted — daemons claim delegated steps per
project, so a project-less run could never be auto-claimed. The run `input`
is restated into every step's prompt, not just the first, and a multi-step
run prepends a self-orientation header to each step prompt
(`WorkflowAdvanceJob#workflow_header`). A run can also be launched from
inside a chat — `Agent::WorkflowHandoff` turns the agent's
`metis_start_workflow` tool call into a `WorkflowRun.start`, folding the
chat transcript + attachment links into the run `input`.
`WorkflowAdvanceJob` is the engine: it starts each step as a normal turn via
`ConversationTurn.start`, parks the run on `awaiting_approval` when a step's
`gate` is `approval` (approve / request changes / reject in the run UI), and
on `awaiting_local` when a step is **delegated** — dispatched to the user's
own machine instead of running as a cloud turn. Run visibility is the
launcher's choice (`Conversation#visibility`): a team-visible run is openable
by any member, who can act on its gates and claim its local steps.
`WorkflowBroadcaster` owns the run's live DOM. See `docs/workflows.md`.

The **local bridge** (`docs/local-bridge.md`) is the delegation transport:
a pull API under `app/controllers/api/bridge/` (REST core + an
unadvertised MCP facade + a skill endpoint serving the daemon's
setup/ops guide), bearer-authed by a per-user token
(`User#bridge_token_digest`, generated in account settings). A local agent
claims a dispatched task (`Task.claim_next_for`, `FOR UPDATE SKIP LOCKED`),
works it in the user's own checkout, and reports a result; the run resumes.
A recurring sweeper reclaims claims that go silent (progress posts are the
heartbeat), and `events`/`result` answer `410 Gone` once a task is
cancelled or reclaimed. Metis never drives the user's machine — the local
agent pulls. **`clients/metis/`** is the unattended client: a Go daemon
(`metis`, stdlib-only, its own `go test` suite + CI job) that polls one or
more deployments, runs pi / Claude Code / Codex headless in per-run git
worktrees under `~/.metis/worktrees/` (up to `max_workers` tasks concurrently), and
installs as a login service via `metis install`. It releases via nested-module
tags (`clients/metis/v*` → the `daemon-release` workflow builds binaries onto a
GitHub release) and self-updates from them via `metis upgrade`.

The **run board** (`BoardController`, `docs/workflows.md`) is a read-only
cross-project view of every visible `WorkflowRun`, grouped into status
columns (queued / running / awaiting_approval / awaiting_local / done) within
per-project swimlanes, plus an actor rail of who/what is acting (people
with open gates, bridge machines with a coarse online/stale light). Two
table-less read models back it — `Board` (the grid) and `BoardPresence`
(the rail) — both reading `Conversation.board_visible(user, scope,
project_ids)` so they share one visibility definition; filters are scope
(all / mine / needs_me), project set, and a Done recency window. The
actor rail is polled (~20s) so presence ages without a reload.

A conversation can also be **forked** from any assistant turn
(`Agent::ConversationForker`; `Conversation#forked_from_message`).

### Routines

A `Routine` (team-owned) is a saved prompt that fires on its own — on a
cron `schedule` or a `webhook` event — each fire running as a normal turn
via `ConversationTurn.start` (tagged `Conversation#routine_id`). It has no
own engine and is **not** bound to a workflow: the prompt is generic and
may itself call `metis_start_workflow`. Three firing paths —
`RoutineSchedulerJob` (every minute, `Routine.due`), `Routine::EventDispatcher`
(off `WebhookEvent#after_create_commit`, the trigger half of the
collect-then-trigger webhook split), and manual `run`. Managed from the
`/settings/routines` UI and from chat (`Agent::RoutineManager` over
`Agent::HostBridge`; agent-created routines start disabled). Cron is parsed
with **fugit** (IANA zone embedded as the trailing field). See
[`docs/routines.md`](docs/routines.md).

A fire is an **unattended run** (`Agent::RunPolicy`): only what the routine
grants (`trigger_config["grants"]` — connectors, a provider grant covering
all connectors that share its token, and actions like `start_workflow`)
reaches the sandbox, HostBridge allows only listed ops (memory writes only in
the memory review), skills written to disk are discarded, and
`UnattendedBudget` caps daily runs and cost. The limit is which
credentials enter the sandbox, never the prompt. See
[`docs/unattended-runs.md`](docs/unattended-runs.md).

### User memory

Metis learns each user as they chat. `UserMemory` (team + user, encrypted,
typed by `kind` / `source` / `confidence`) is recorded by the agent's own
`metis_remember` / `metis_update_memory` / `metis_forget` tools
(`Agent::MemoryManager` over `Agent::HostBridge`), shown every turn by
`Agent::Identity`, and managed at `/settings/memory`. Replies record which
memories shaped them and whether the user corrected, cancelled or forked
them; a nightly per-user "Memory review" routine (`MemoryReview`) reads
`Agent::MemoryReport` (which also carries gate decisions, hunch outcomes and
30 days of corrections) and tidies the memories, skipping quiet nights. Every
change is a `MemoryChange` (before/after, actor, reason) shown on the memory
page, and the review may propose one disabled skill a night, visible only to
its user (`Skill#proposed_by`). See [`docs/memory.md`](docs/memory.md).

### Hunches

A **hunch** is finished work Metis prepared before the user asked. A per-user
"Foresight" routine (`Foresight`, same pattern as `MemoryReview`) runs each
morning, works out where the user is heading from their memories, recent chats,
the connectors its routine is granted (calendar, email, issues, docs) and the
`Direction`s they named (the outside world to watch), and records up to three `Hunch`es through
`metis_record_hunch` (`Agent::ForesightManager` over HostBridge, allowed
unattended only in that routine). The `/hunches` page shows them with Continue in chat /
Useful / Dismiss and a **Read my mind** button; outcomes (`used`, `dismissed`,
`expired`) are the measure. A commitment or goal memory with a due date
wakes Foresight the day before (`PrepareDueCommitmentsJob`), and the Hunches
badge and lists update live. The home page shows the top three ready
hunches under the composer. Directions are managed on the
Hunches tab. See [`docs/hunches.md`](docs/hunches.md).

### Decisions

P4's decision log: each time Metis prepares, proposes or does something on its
own (a review memory write, a hunch, a skill proposal, a workflow gate) it
records a `Decision` (team + user; kind from `DecisionKind`, level, why,
evidence, `subject_gid`), settled later from what the user did: kept, edited,
rejected, undone or expired. The review's memory writes can be undone while
their window is open (Activity, or the memory page). A hunch can carry a
workflow to start (`workflow.start`), shown with **Do it**. Each kind has a
level per user (`Autonomy`): an undo or reject drops an acting kind a level,
and the review at propose suggests memory changes the user applies; a streak
of kept ones earns a promotion card on the home page, and `/settings/autonomy`
moves levels by hand. Foresight can also pause (or suggest pausing) a direction
that keeps finding nothing (`direction.pause`) and set aside an outdated hunch
(`hunch.dismiss`). Shown on the Hunches
tab's **Activity** view (`DecisionsController`). See
[`docs/decisions.md`](docs/decisions.md).

## Conventions

- **Tenancy is `Team`-only.** Every ownable resource (`Conversation`,
  `Connector`, `Project`, `Skill`, `Workflow`, `WorkflowRun`) has
  `belongs_to :team`. A user's personal account is a team of one.
  Authorization starts at `resource.team.members.include?(user)` — no
  `User`-vs-`Team` branch, no polymorphic `owner`. A resource may add a
  scope within the team (`visibility` personal/team + a user, via
  `visible_to` / `manageable_by?`; today `Conversation`, `Routine`). See
  `docs/tenancy.md` and `docs/teams.md`.
- Models use integer enums: `Conversation#visibility`, `Message#role`,
  `Message#streaming_status`, `Message#kind`, `Connector#transport`,
  `WorkflowRun#status`, `Task#status`, `Task#gate`, `Workflow#trigger_source`,
  `Membership#role`, `Invitation#role`, `WebhookEvent#provider`,
  `Routine#trigger_source`, `Routine#visibility`, `UserMemory#kind`,
  `UserMemory#source`, `UserMemory#confidence`, `Direction#status`,
  `Hunch#impact`, `Hunch#confidence`, `Hunch#status`, `MemoryChange#action`,
  `MemoryChange#actor`, `Decision#level`, `Decision#status`, `Decision#outcome`.
- User-facing copy lives in `config/locales/*.en.yml` (split by surface:
  `views_*`, `flash`, `mailers`, `models`, …), reached via `t(...)` / `I18n.t`
  — not inline strings. English is the baseline.
- Test parallelization is gated behind a high threshold (`threshold: 5000`
  in `test/test_helper.rb`) on purpose — parallel workers share the
  filesystem and race on per-conversation scratch paths.
- Background jobs run on Solid Queue (in production); Solid Cache/Cable back
  Rails cache and Action Cable.

## Code style

- **Comments — default to none.** Write one only when the *why* isn't
  obvious from the code: a hidden constraint, an external-API quirk, a
  public-API contract another file consumes, a magic constant, or a
  ticketed `TODO(FLA-123)`. Don't restate the code, justify the design,
  narrate sibling files, or label sections (`# === helpers ===`).
  Sentence case, single `#`, ≤2 lines. **Earn-its-place test:** delete
  the comment, re-read the code — if no information is lost, it was
  noise.
- **Models**: ordering is validations → associations → scopes → methods.
  Use `store_accessor` for jsonb-backed flexible fields. Scopes for
  every common query — no inline `where` chains in controllers or jobs.
- **Controllers**: strong params for every create/update; delegate
  business logic to services or model methods; `respond_to` with both
  `turbo_stream` and `html` for dual-format actions.
- **Jobs**: rescue, mark the tracking record `failed`, and broadcast —
  don't let the UI hang on a silent error. (`ChatJob` is the canonical
  example.)
