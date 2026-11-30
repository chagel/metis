# Metis Model Details

The full domain is small on purpose — Metis is a chat UI in front of pi, not its own agent platform.

## User

Devise + OmniAuth. Identity-first lookup; email is fallback only when
the provider's address is verified (anchored noreply pattern check
prevents pseudo-emails from matching real ones).

```ruby
devise :database_authenticatable, :registerable, :recoverable,
       :rememberable, :validatable, :omniauthable,
       omniauth_providers: %i[github google_oauth2]

has_many :memberships, dependent: :destroy
has_many :teams, through: :memberships
has_many :conversations, dependent: :destroy
has_many :connector_credentials, dependent: :destroy
has_many :identities, dependent: :destroy        # (provider, uid) lookup keys
# iana_timezone — the user's zone as IANA (cron/fugit needs it), else "UTC".
has_many :oauth_grants, dependent: :destroy      # token + scope set per provider
has_many :artifact_shares, foreign_key: :created_by_id  # public artifact links minted
has_one_attached :avatar

after_create :create_personal_team               # team-of-one at signup

def personal_team = teams.find_by(personal: true)

# Personalization columns rendered into AGENTS.md / used by the UI:
#   display_name, avatar_url, about_you, custom_instructions,
#   preferred_model, language, theme, timezone.
# superuser (boolean) gates catalog sync + admin surfaces.

# Local bridge (docs/local-bridge.md): one personal-access token per user.
#   bridge_token_digest — SHA-256 of the mbt_… token (unique index); the
#     plaintext is shown once, regenerating revokes.
#     User.authenticate_bridge_token(token) is the API lookup.
#   bridge_token_hint — last 4 chars of the token (not a secret), for the
#     "mbt_…abcd" label in account settings.
#   bridge_seen_at, bridge_client — presence heartbeat + self-reported
#     machine name, stamped by every authed bridge call (bridge_seen!);
#     the board's actor rail reads both (BoardPresence#machines).
#   auto_claim_tasks (default true) — when off, the daemon must claim
#     delegated tasks manually instead of FIFO auto-claim.
```

`User.from_omniauth(auth)`:
- Looks up `Identity.find_by(provider:, uid:)` first (durable handle).
- Falls back to `find_or_initialize_by(email:)` only when the address
  is verified per `email_verified_for?(auth)` (GitHub: always true on
  `user:email` scope; Google: explicit `email_verified == true`).
- Unverified → `noreply_email(auth)` synthesizes `<uid>+<handle>@<provider>.users.noreply.metis`.
- Wraps the create in a transaction with a one-shot retry: on
  `RecordNotUnique`, the loser re-reads `Identity` and finds the
  winner. Handles the concurrent-first-sign-in race.
- `backfill_real_email` promotes a placeholder to a real email when
  the provider later starts returning one (never the reverse).

## Team

The single tenancy unit (`docs/tenancy.md`). Every ownable resource
belongs to a team.

```ruby
has_many :memberships, dependent: :destroy
has_many :members, through: :memberships, source: :user
has_many :conversations, dependent: :destroy
has_many :connectors, dependent: :destroy
has_many :skills, dependent: :destroy
has_many :projects, dependent: :destroy
has_many :workflows, dependent: :destroy
has_many :workflow_runs, dependent: :destroy
has_many :routines, dependent: :destroy
has_many :webhook_events, dependent: :destroy
has_many :artifact_shares, dependent: :delete_all
has_many :invitations, dependent: :destroy

# A `personal` boolean marks the team-of-one created at signup.
```

## Membership

Joins user → team with a role. No polymorphic `owner`.

```ruby
belongs_to :user
belongs_to :team

enum :role, { member: 0, admin: 1, owner: 2 }
validates :user_id, uniqueness: { scope: :team_id }

# memory_deletions (jsonb, default []) — memories the user deleted on the
# memory page, as { kind, at } with no text, kept 30 days for the review.
def record_memory_deletions!(kinds)
def memory_deletions_since(time)   # { kind => count }

# Leaving a team: the user's memories there and personal routines are
# deleted; team routines that run as them are paused.
after_destroy { UserMemory.for(user, team).delete_all }   # also Hunch and Direction
```

## Identity

A `(provider, uid)` pair — the durable handle the OmniAuth callback
uses to recognize an existing user. **Not** the same as `OauthGrant`
(Identity stores the omniauth strategy name like `google_oauth2`;
OauthGrant stores the canonical provider like `google` —
`OauthBroker.normalize_provider` bridges them).

```ruby
belongs_to :user
validates :provider, presence: true
validates :uid, presence: true, uniqueness: { scope: :provider }
```

## OauthGrant

**The single source of truth for OAuth tokens.** One per
`(user, provider)`, holding access + refresh tokens and the union of
every scope ever granted across all connectors wired to that
provider. `ConnectorCredential` rows for OAuth-shaped connectors are
*presence markers* — the tokens live here.

```ruby
belongs_to :user

encrypts :access_token
encrypts :refresh_token

validates :provider, uniqueness: { scope: :user_id },
                     inclusion: { in: OauthBroker::PROVIDERS }

REFRESH_LEEWAY      = 60.seconds   # treat tokens this close to expiry as stale
DEFAULT_EXPIRES_IN  = 1.hour       # fallback when neither response nor prior grant has expiry

def fresh?  # expires_at present AND > REFRESH_LEEWAY in the future
def scope_set       # array of granted scopes (space- or comma-separated input)
def covers?(required)  # every scope in `required` is in scope_set
def absorb!(response, at: Time.current)
  # Replaces (not unions) scopes when the response carries them —
  # otherwise covers? returns true for a scope the user just revoked
  # on the consent screen. Preserves prior refresh_token when omitted
  # (Google omits on refresh). Falls back to DEFAULT_EXPIRES_IN if
  # neither response nor prior grant has expires_at — without this
  # legacy backfill rows refresh on every chat turn.
def remove_scopes!(scopes_to_remove)
  # Drops scopes locally when a connector is disconnected. Does NOT
  # touch the grant at the provider; revocation is handled separately
  # when the last OAuth connector for a provider is disconnected.
```

## Connector

One configured MCP server, owned by a team. Becomes a `mcpServers`
entry in the per-turn `.pi/mcp.json` rendered by `Agent::McpConfig`.

```ruby
belongs_to :team
has_many :connector_credentials, dependent: :destroy

# stdio → `command` server entry; http → `url` server entry;
# cli → omitted from `.pi/mcp.json`, authorized via Runtime#sandbox_env
# (used today by the gws Google Workspace fallback).
enum :transport, { stdio: 0, http: 1, cli: 2 }

# settings (jsonb) store_accessor:
#   bot_enabled         — admin opt-in for the github_bot installation
#     token (off by default; installation-wide, shared team-wide).
#   bot_installation_id — which App installation the bot acts through
#     when the App has several (nil → GITHUB_APP_INSTALLATION_ID).
#   GithubApp::BotServer reads both to stage the `github_bot` server.
#   linear_organization_id — the authorizing Linear workspace's org id,
#     captured on OAuth; inbound app-webhook deliveries resolve to the
#     team via `for_linear_organization(org_id)`.

validates :name, format: { with: /\A[a-z0-9][a-z0-9_-]*\z/i },
                 uniqueness: { scope: :team_id }
validate :definition_matches_transport  # stdio needs "command", http needs "url"

def credential_for(user)
  # The member's own credential if set, else the team's shared one.
  connector_credentials.find_by(user: user) || connector_credentials.find_by(user: nil)
end

def catalog_app
  # The ConnectorCatalog::App this connector was created from, or
  # nil for a custom (off-catalog) connector.
  ConnectorCatalog.find(catalog_key)
end
```

## ConnectorCredential

A per-member presence marker on a team's Connector. For **token-auth**
connectors, the secret IS here (in the `headers` envelope on the
encrypted `credentials` column). For **OAuth-shaped** connectors, the
token lives in `OauthGrant` — this row just records "this member
wired this connector up".

A row with `user_id = nil` is the team's shared credential (a service
account, only meaningful for token-auth).

```ruby
belongs_to :connector
belongs_to :user, optional: true

encrypts :credentials
validates :user_id, uniqueness: { scope: :connector_id }

# external_login — the provider-side account handle captured at connect
# time (display only).

def credential_map
  # The header bag ("Authorization" => "Bearer xyz") to merge into
  # the connector's .pi/mcp.json entry. Token-auth stores these
  # directly; OAuth returns {} — runtime projects the live token
  # through the catalog's credential format.
end

def oauth_grant
  # The user's grant for the connector's provider, or nil. Same
  # grant covers every connector wired to the same provider.
end

def oauth_ready?
  # OAuth-shaped + token present + scopes cover the catalog's
  # required scopes. For GitHub (scope_check_meaningful? == false),
  # token presence is the only gate — App install permissions are
  # the real authorization.
end
```

## Project

User-managed R&D context owned by a team — a `name`, a freeform `about`,
and bound external resources in `external_refs` (jsonb, default `{}`).
Conversations attach to a project; the team's project catalog is rendered
into per-turn `AGENTS.md` for lookup-by-mention. Inbound webhooks match a
delivery against the external refs to fill `WebhookEvent#project`.

```ruby
belongs_to :team
belongs_to :created_by, class_name: "User", optional: true
belongs_to :updated_by, class_name: "User", optional: true
has_many :conversations, dependent: :nullify

# github_repo — "owner/name" on GitHub; linear_project — the Linear
# project's UUID. Both normalized before validation (pasted URL /
# trailing .git forgiven, lowercased).
store_accessor :external_refs, :github_repo, :linear_project

validates :name, presence: true,
                  uniqueness: { scope: :team_id },
                  length: { maximum: NAME_MAX }
validates :github_repo,    format: { with: %r{\A[\w.-]+/[\w.-]+\z} }, allow_blank: true
validates :linear_project, format: { with: /\A[0-9a-f-]{8,}\z/i },   allow_blank: true

scope :recent, -> { order(updated_at: :desc) }
scope :named,  ->(name) { where("LOWER(name) = LOWER(?)", name.to_s.strip) }
scope :for_github_repo,    ->(full_name) { … }  # webhook → project resolution
scope :for_linear_project, ->(id) { … }

# Binding a ref retroactively claims already-collected orphan events
# (WebhookEvent rows with project_id nil that match the new ref).
after_save :adopt_orphan_events, if: :saved_change_to_external_refs?
before_destroy :forbid_active_runs   # a project with active runs can't be deleted
```

## Conversation

```ruby
# In-app team visibility; the public share link (share_token) stays a
# separate, explicit owner action.
enum :visibility, { personal: 0, team: 1 }, prefix: :visibility

belongs_to :user
belongs_to :team
belongs_to :project, optional: true
belongs_to :forked_from_message, class_name: "Message", optional: true
belongs_to :routine, optional: true   # present when a Routine fired this conversation
has_many :messages, dependent: :destroy
has_one :workflow_run, dependent: :destroy   # nil for a normal chat
has_many :senders, -> { merge(Message.user).distinct.order(:id) }  # participants
has_one :inflight_message, -> { inflight }, class_name: "Message"

before_validation :default_team, on: :create  # defaults to user.personal_team
before_destroy :kill_paused_e2b_sandbox       # E2B doesn't auto-clean
before_destroy :kill_daytona_sandbox          # Daytona stop/start sandbox
after_destroy_commit :cleanup_persistent_workspace  # CleanupPersistentWorkspaceJob

scope :recent,   -> { order(updated_at: :desc) }
scope :active,   -> { where(archived_at: nil) }
scope :archived, -> { where.not(archived_at: nil) }
scope :starred,  -> { where.not(starred_at: nil) }
scope :shared,   -> { where.not(share_token: nil) }
# The three sidebar kinds, in the row's identity precedence: a workflow
# run, else a routine fire, else a plain chat.
scope :chats,     -> { where(routine_id: nil).where.missing(:workflow_run) }
scope :workflows, -> { where.associated(:workflow_run) }
scope :routines,  -> { where.not(routine_id: nil) }
scope :for_team, ->(team) { where(team: team) }
# The visibility rule, in one place: the launcher always, teammates only
# when team-visible. Every surface applies it through this scope or
# #accessible_to?.
scope :accessible_to, ->(user) { where(visibility: :team).or(where(user_id: user.id)) }
# Batches everything a sidebar row asks (run pill, running dot,
# participant avatars) for the whole page.
scope :preloaded_for_sidebar, -> { … }
# The conversation set every board view draws from — visible to the user
# (accessible_to), narrowed by scope (:mine → own only) and a project
# filter. Shared by Board (grid) and BoardPresence (actor rail) so they
# can't diverge; run-level facets (done window, needs_me) stay per-caller.
scope :board_visible, ->(user, board_scope, project_ids) { … }

# Persisted per-turn:
#   settings       — provider/model picked in the composer (jsonb)
#   backend_session_id — pi's --session-dir handle for --continue
#   agent_model    — {id, name, provider} pi actually resolved
#   runtime_state  — { "runtime" => "local|docker|e2b|daytona|microsandbox", … }
#   context_usage  — { tokens, contextWindow, percent } per latest turn
#   e2b_sandbox_id     — for Runtime::E2b resume across turns
#   daytona_sandbox_id — for Runtime::Daytona start across turns
#   cancel_requested_at — set by #request_cancel!, polled by ChatJob
# Sharing / inbox columns: title, share_token (public read link),
#   starred_at, archived_at.
# Forking: forked_from_message marks the fork point; fork_pending defers
#   copying the source session scope to the fork's first turn
#   (Agent::ForkPreparer, run at ChatJob start).

def model_label    # agent_model["name"] || settings["model"]
def runtime_label  # runtime_state["runtime"]
def turn_in_progress?
  # Returns true while an assistant message is :pending or :streaming;
  # MessagesController uses this to refuse a concurrent turn (also
  # backed by a partial unique index that catches the TOCTOU race).
def request_cancel!  # stamps cancel_requested_at; ChatJob polls every 15 events

def uploaded_attachments
  # Every image and file attached across the conversation, plus a workflow
  # run's own seed uploads (its steps post none) — projected into
  # workspace/uploads/ each turn (durable input, not session state).
  posted = messages.with_attached_images.with_attached_files.flat_map do |message|
    message.images.attachments + message.files.attachments
  end
  workflow_run&.uploads&.attachments.to_a + posted
end

def replayable_history
  # Prior user/assistant turns (excludes the in-flight turn), replayed
  # into a fresh sandbox by Agent::Identity when the predecessor holding
  # pi's transcript was reaped. The working tree dies; history doesn't.
end
```

## Message

```ruby
enum :role,             { user: 0, assistant: 1, tool: 2, system: 3 }
enum :streaming_status, { pending: 0, streaming: 1, done: 2, errored: 3, canceled: 4 }
# kind renders workflow-engine messages as run markers instead of chat
# bubbles: step prompts, local-task reports, gate review feedback, and the
# handoff note when a chat starts a workflow run (Agent::WorkflowHandoff).
enum :kind,             { chat: 0, step_prompt: 1, local_report: 2, review: 3, handoff: 4 }

belongs_to :conversation, touch: true
belongs_to :sender, class_name: "User", optional: true  # who sent a user message
has_many_attached :images     # sent inline via pi vision and staged into uploads/
has_many_attached :files      # staged into workspace/uploads/
has_many_attached :artifacts  # agent-published files, populated by ChatJob

encrypts :content
encrypts :reasoning
encrypts :correction_note

# Memory signals: applied_memory_ids (bigint[]) — the UserMemory rows that
# shaped this reply; corrected_at + correction_note — the user corrected it.
scope :replies_of, ->(user, team) { ... }   # assistant replies in that user's team convos
scope :applying_memories, -> { where("cardinality(messages.applied_memory_ids) > 0") }

ALLOWED_IMAGE_TYPES = %w[image/jpeg image/png image/gif image/webp]
ALLOWED_FILE_TYPES  = %w[application/pdf text/plain text/csv text/markdown
                         application/json application/xml text/xml]
MAX_UPLOAD_SIZE = 10.megabytes

# Per-turn usage columns (deltas vs prior turns, computed in ChatJob):
#   input_tokens, output_tokens, cache_read_tokens
#   cost      : decimal(12,6) USD for the turn, straight from pi
#   model_key : the model that served the turn (pi's resolved id)
#   started_at, finished_at : turn timing
# tool_calls : jsonb array — one entry per tool call, accumulated across
#              started/progress/finished events.
# native_ref (jsonb) — the raw pi payload behind the message, for native
#              view helpers; tool_call_id (string) — pi's id for a tool row.

def duration  # finished_at - started_at, or nil
```

`ChatJob` scrubs `\x00` from every persisted string/array/hash —
PostgreSQL refuses U+0000 in text/jsonb, and pi occasionally emits one
inside a tool call payload (binary leak, malformed file read).

## Workflow

A team's reusable multi-step recipe (`docs/workflows.md`). `steps` is a
jsonb array — each step a `{ name, prompt, gate, run }` hash; `run:
"local"` marks the step delegated to the user's machine.

```ruby
belongs_to :team
belongs_to :default_project, class_name: "Project", optional: true
has_many :workflow_runs, dependent: :nullify

enum :trigger_source, { manual: 0, webhook: 1, schedule: 2, api: 3 }, default: :manual
# name, description, steps (jsonb), trigger_config (jsonb), enabled,
# default_project_id (nullable — pre-selects the launch project,
# overridable per run; validated in-team).
```

## WorkflowRun

One execution of a workflow (or an ad-hoc step list — `workflow` is
optional). Backed 1:1 by a `Conversation` the engine drives; one `Task`
per step.

```ruby
belongs_to :team
belongs_to :workflow, optional: true   # nil = ad-hoc run
belongs_to :conversation               # unique index — one run per conversation
has_many :tasks, -> { order(:position) }, dependent: :destroy

enum :status, { pending: 0, running: 1, awaiting_approval: 2,
                completed: 3, failed: 4, cancelled: 5, awaiting_local: 6,
                queued: 7 }, default: :pending

scope :active,   -> { where(status: %i[queued pending running awaiting_approval awaiting_local]) }
scope :awaiting, -> { where(status: %i[queued awaiting_approval awaiting_local]) }  # "Needs you"

# Run.start(team:, user:, project:, workflow:, steps:, input:, visibility:, …)
#   creates conversation + run + tasks in one txn, enqueues
#   WorkflowAdvanceJob. `project:` is REQUIRED — raises ArgumentError on nil
#   (daemons claim delegated steps per project); a project with active runs
#   can't be destroyed. `input` is restated into every step's prompt (not
#   just the first); `visibility` is the launcher's choice (team-visible
#   runs are openable and actionable by any member).
# Run.signal_turn_finished(conversation) — called by ChatJob when a turn
#   settles; re-enqueues the advance job if this conversation's run is active.
```

## Task

One step of a run (`docs/workflows.md`); a **delegated** task
(`docs/local-bridge.md`) runs on the user's own machine via the bridge
pull API instead of as a cloud turn.

```ruby
belongs_to :workflow_run
belongs_to :assistant_message, class_name: "Message", optional: true  # the step's cloud turn
belongs_to :approved_by, class_name: "User", optional: true
belongs_to :claimed_by_user, class_name: "User", optional: true       # claim identity

enum :status, { pending: 0, running: 1, awaiting_approval: 2,
                completed: 3, rejected: 4, failed: 5, skipped: 6 }
enum :gate,   { auto: 0, approval: 1 }   # "none" would clash with Model.none

scope :dispatched,   -> { running.where(delegated: true) }   # waiting for a local pull
scope :claimable_by, ->(user) { delegated_for(user).running.unclaimed }

# claim_next_for(user, client:, id:, project:) — FIFO claim across the
#   user's teams (optionally narrowed to one project),
#   FOR UPDATE SKIP LOCKED so concurrent pollers get distinct tasks.
#   `client` is the self-reported machine name (X-Bridge-Client header).
# ref — Sentry-style short reference ("CHEESE-1G"), derived from the id
#   (base-36), no column; dereference accepts either form.
# decided_at — when a gate was approved / rejected or the step failed.
# progress (jsonb array) — log_progress! appends bridge progress notes.
# result (jsonb { status, summary, artifacts }) — read via result_failed?,
#   result_summary, result_artifact_urls.
```

## Routine

A team's saved prompt that fires on its own — on a cron `schedule` or a
`webhook` event (`docs/routines.md`). Each fire is a normal chat turn via
`ConversationTurn.start` in a fresh conversation tagged
`Conversation#routine_id`; no engine of its own, not bound to a workflow.

```ruby
belongs_to :team
belongs_to :user                       # fired conversations are owned by this user
belongs_to :project, optional: true    # validated in-team
has_many :conversations, dependent: :nullify

enum :trigger_source, { schedule: 0, webhook: 1 }, default: :schedule
enum :visibility,     { personal: 0, team: 1 }, prefix: :visibility, default: :personal

store_accessor :trigger_config, :variables   # prompt {{variable}} substitutions

# name, prompt (null: false), cron, timezone (default "UTC"), event_type,
# enabled (default true), last_run_at, next_run_at, trigger_config (jsonb).
# cron required on schedule, event_type on webhook; cron must be exactly
# 5 fields (the IANA zone is appended as fugit's 6th field).

scope :active, -> { where(enabled: true) }
scope :due,    -> { active.schedule.where("next_run_at <= ?", Time.current) }
scope :named,  ->(name) { where("LOWER(name) = LOWER(?)", name.to_s.strip).order(:id) }

# Names are unique per user among personal routines, per team among team ones.
# trigger_config["grants"] = { "connectors" => [...], "actions" => [...] }
# — what an unattended fire may reach (Agent::RunPolicy); set only by the form.
# trigger_config["purpose"] = "memory_review" marks the nightly memory review.
def granted_connectors      # connector names, "github_bot", "provider:<key>"
def granted_actions         # e.g. ["start_workflow"]
def grantable_connectors    # label => grant for the form; provider-grouped
def grantable_actions
def purpose_routine           # MemoryReview / Foresight (PurposeRoutine.for) or nil
def memory_review?

def fire!(event: nil)
  # Under a lock on the user: UnattendedBudget#check! (raises
  # UnattendedBudget::Exceeded), then a fresh conversation (routine's
  # user/team/project, settings + "fired_by_routine" => true, routine's
  # visibility, title = name). Then starts one turn and stamps last_run_at.
  # `event` (a WebhookEvent) feeds the prompt's event_* variables.
def fire_scheduled!
  # Scheduler path: row-locked so overlapping ticks can't double-fire,
  # advances next_run_at past now so it won't reselect. Skips a memory
  # review with no activity and a fire over budget (logged), still advancing.
def matches_event?(event)
  # Exact event_type match, or a "pull_request.*" prefix wildcard.
```

## WebhookEvent

A raw inbound provider event, collected and then fanned out to the team's
matching event routines — the collect half of the collect-then-trigger
webhook split.

```ruby
belongs_to :team
belongs_to :project, optional: true   # nil for account-level events or an unbound repo

enum :provider, { github: 0, linear: 1 }

validates :event_type, presence: true
# external_id (unique per provider when present — delivery dedup),
# payload (jsonb), source_installation_id.

scope :recent,      -> { order(created_at: :desc) }
scope :for_project, ->(project) { where(project: project) }

after_create_commit :dispatch_routines   # the trigger half (RoutineDispatchJob)

def present
  # WebhookEvent::Presenter (or Presenter::Linear) — table-less
  # activity-line presenters in app/models/webhook_event/.
```

## LlmProvider & LlmModel

The deployment's LLM catalog — what the composer offers and the cost basis
for usage. Curated by a superuser, refreshed from pi by
`Agent::ModelCatalogSync` (pi's `get_available_models` is the source of
truth for *what exists*; rows add operator curation). Deployment-level, like
provider API keys — no per-user catalog.

```ruby
# LlmProvider
has_many :llm_models, dependent: :destroy
# key (e.g. "anthropic"), label, position. Unique on key.

# LlmModel
belongs_to :llm_provider
# key, label, context_window, max_tokens, reasoning (bool),
# input_modalities (jsonb), cost (jsonb), enabled, position, last_seen_at.
# Curation (enabled/label/position) is sticky across syncs; models pi
# stops reporting are kept and flagged stale by last_seen_at, never deleted.
# deployment_default (bool, unique partial index) — the superuser's pick on
# the Models page; the last fallback for a new conversation's model.
def make_deployment_default!   # clears any other, sets this one + enabled
```

## UserMemory

What the agent has learned about one user in one team (`docs/memory.md`).

```ruby
MAX_CONTENT = 500
MAX_PER_USER = 100   # per user per team, checked on create

enum :kind,       { preference: 0, correction: 1, fact: 2, goal: 3, commitment: 4, experience: 5 }
enum :source,     { stated: 0, inferred: 1 }, prefix: true
enum :confidence, { low: 0, medium: 1, high: 2 }, prefix: true

belongs_to :team
belongs_to :user
belongs_to :source_conversation, class_name: "Conversation", optional: true  # FK nullify

has_many :memory_changes   # newest first

encrypts :content
# edited_by_user_at, last_applied_at,
# due_on (date; goal/commitment only), prepared_for_due_on (Foresight fired for that date)
SNAPSHOT = %w[content kind confidence source due_on]   # what a MemoryChange records
DATED_KINDS = %w[commitment goal]

after_create_commit :ensure_review       # MemoryReview.ensure_for(user, team)
after_save_commit :ensure_foresight      # on a new due_on: Foresight.ensure_for (a paused one stays paused)
# after_create / after_update (SNAPSHOT changed) / before_destroy → MemoryChange.record!

scope :for, ->(user, team) { where(user: user, team: team) }
scope :due_unprepared                 # dated, due_on set, prepared_for_due_on IS DISTINCT FROM due_on
def self.available_in?(conversation)  # not a workflow run, user still a member
def changed_by(actor, conversation: nil, reason: nil)  # tags the next write's MemoryChange; returns self
def confirm!                          # stated + high, by :user
def forget_by_user!
def edit_by_user(attrs)               # content (+ due_on for dated kinds); a content change → stated + high
```

## MemoryChange

One change to a user's memory, shown on the memory page so consolidation is
never silent. Snapshots outlive a forgotten memory.

```ruby
RETENTION = 90.days
enum :action, { created: 0, updated: 1, forgotten: 2 }
enum :actor,  { review: 0, chat: 1, user: 2, system: 3 }, prefix: :by
belongs_to :team
belongs_to :user
belongs_to :user_memory, optional: true    # FK nullify
belongs_to :conversation, optional: true   # FK nullify
serialize :before, :after, coder: JSON     # UserMemory::SNAPSHOT hashes
encrypts :before, :after, :reason
scope :for, ->(user, team) { where(user: user, team: team) }
scope :recent                              # within RETENTION, newest first
def self.record!(memory, action)           # actor from memory.change_actor, else :system
def self.prune!                            # daily (config/recurring.yml)
```

## Decision

What Metis proposed or did for a user, why, and how it turned out (P4's
decision log, `docs/decisions.md`). Owned by its team; points at its subject.

```ruby
RETENTION = 90.days
enum :level,   { prepare: 0, propose: 1, act_with_undo: 2, act_silently: 3 }  # DecisionKind::LEVELS
enum :status,  { proposed: 0, done: 1 }
enum :outcome, { accepted_unchanged: 0, accepted_edited: 1, rejected: 2, undone: 3, expired: 4 }, prefix: true
belongs_to :team
belongs_to :user
belongs_to :conversation, optional: true   # the run that decided it; FK nullify
serialize :params, coder: JSON
encrypts :summary, :rationale, :params   # params: what a suggestion would do ({ op: created|updated|forgotten, memory_id, change_id, attrs | changes: { field => [from, to] } })
# kind (DecisionKind key: memory.write / hunch.prepare / skill.publish / workflow.gate / workflow.start),
# evidence (jsonb [{ title, url }]), subject_gid (GlobalID, not a polymorphic owner),
# decided_at, undo_until (end of the kind's window: undo an action, apply a suggestion), outcome_at
# level: the kind's level when decided (Autonomy.level_for)
enum :moved_to, DecisionKind::LEVELS, prefix: true   # the level an undo/reject of it demoted the kind to
scope :for, :newest_first, :open, :settled, :about   # about(subject) by GlobalID
scope :suggested                       # proposed, open, with params
after_update_commit                    # outcome set → Autonomy.tally!
def self.record!(kind, subject:, user:, team:, summary:, status: :done, ...)  # never raises
def self.summary_for(user, &)          # the user's language, not the job's
def self.settle!(subject, outcome, kind: nil)  # the latest open decision about it (of that kind); never raises
def self.settle_all!(subjects, outcome, in_window: false)
def self.settle_due!                   # hourly: open past undo_until → kept (a suggestion → expired)
def self.prune!                        # daily: settled, older than RETENTION
def self.outcome_counts(decisions)
def undoable?                          # done, unsettled, window open (scope :undoable)
def undo!                              # undone + subject.undo!, atomically; raises CannotUndo
def suggestion_open?
def apply! / dismiss!                  # a suggestion: UserMemory.apply_suggestion! (kept) / rejected; raise CannotApply
```

## Autonomy

How far a user lets Metis act on one kind in one team (`docs/decisions.md`).

```ruby
SNOOZE = 30.days
enum :level, DecisionKind::LEVELS
enum :cap, DecisionKind::LEVELS, prefix: true   # the user's Never: no higher than this
belongs_to :team                       # FK cascade
belongs_to :user                       # FK cascade
# kind (unique per team + user), streak (kept outcomes in a row at this level), changed_at, snoozed_until
def self.level_for(user, team, kind)   # no row = DecisionKind start
def self.acts?(user, team, kind)       # level is act_with_undo or above
def self.fetch(user, team, kind)       # the row, created at the kind's start
def self.promotable(user, team)        # streak reached, below ceiling, not snoozed or capped (home card)
def self.tally!(decision)              # kept +1, edited 0; undone/rejected at an acting level drops one level, stamps decision.moved_to
def can_promote?                       # below min(kind ceiling, cap)
def accept!                            # the card's Yes: only while still promotable (row lock)
def promote! / lower! / snooze! / never! / allow!
```

`DecisionKind` is a plain module: `Kind = Data.define(:key, :start, :window, :streak, :ceiling, :handler)`
(`handler`: the model whose `apply_suggestion!` applies a suggestion: `UserMemory`, `Direction`, `Hunch`)
(`streak` set = the kind climbs: `memory.write`, `direction.pause`, `hunch.dismiss`, 5, up to act with undo),
`ALL` keyed by kind, `fetch(key)`, `climbing`, `acting?(level)`. Hooks: `MemoryChange` (by review) and
`Hunch` log on create; `Task` logs a gate on `awaiting_approval` and settles it
on approve / request changes / reject; `Agent::SkillManager.propose` calls
`Skill#log_proposal` and `Skill` settles on enable or delete; `UserMemory` settles review writes on a
user edit or forget inside the window.

## Direction

Something a user asked Metis to follow; explored by the foresight run.

```ruby
MAX_PER_USER = 10
enum :status, { active: 0, paused: 1 }
belongs_to :team
belongs_to :user
has_many :hunches, dependent: :nullify
encrypts :brief, :view
# title (≤120), open_questions (jsonb array), last_explored_at,
# quiet_fires (jsonb set of fire conversation ids that found nothing new since the last finding),
# found_in (the fire that last found something); def quiet_runs = quiet_fires.size (≥ QUIET_RUNS_TO_PAUSE = 3 to pause)
after_create_commit :ensure_foresight   # Foresight.ensure_for(user, team)
after_update_commit :undo_pause         # resumed inside an open pause window → that decision undone
scope :for, ->(user, team) { where(user: user, team: team) }
def self.apply_suggestion!(decision)    # a direction.pause suggestion: pause it if still active
def undo!                               # Decision#undo! of a pause: resume
```

## Hunch

Finished work Metis prepared ahead of the user (`docs/hunches.md`).

```ruby
MAX_PER_RUN = 3
TTL = 14.days
enum :impact,     { low: 0, medium: 1, high: 2 }, prefix: true  # not "value": clashes with Relation.values
enum :confidence, { low: 0, medium: 1, high: 2 }, prefix: true
enum :status,     { ready: 0, used: 1, dismissed: 2, expired: 3, set_aside: 4 }  # set_aside: Metis's tidying, outside the measures
belongs_to :team
belongs_to :user
belongs_to :direction, optional: true                         # FK nullify
belongs_to :source_memory, class_name: "UserMemory", optional: true
belongs_to :conversation, optional: true                      # the foresight run
serialize :action, coder: JSON
encrypts :body, :why_now, :dismiss_reason, :action
# title, evidence (jsonb [{ title, url }]), outcome_at
# action: { kind: "workflow.start", workflow_id, project_id, input } makes it a proposal
scope :newest_first
scope :best_first             # impact desc, then newest (home page)
def self.expire_stale!        # hourly; rebroadcasts each owner's badge
def self.broadcast_badge(user, team)  # ready count over [user, team, :sidebar]
def self.list_target(direction = nil) # live list id; new hunches prepend over [user, team, :hunches]
def self.outcome_counts(hunches)      # used / dismissed / expired, used_rate
def self.outcome_stats(user, team)    # + cost_per_used over every foresight run (nil if unpriced)
def use!                      # Useful, or the first message of a chat continued from it
def dismiss!(reason = nil)
def self.apply_suggestion!(decision)  # a hunch.dismiss suggestion: set_aside! if still ready
def set_aside!(reason)                # Metis takes it off the list: set_aside, own decision settled expired
def undo!                             # Decision#undo! of a set-aside: ready again, own decision reopened
def log_kind                          # its own decision's kind: action kind, else hunch.prepare
def proposal?                 # has an action
def do_it!                    # starts the proposed workflow run; raises CannotAct if it's gone
def prompt                    # prefixed to the first message of a continued chat
```

## Skill

A team's DB-authored pi skill, layered into `workspace/.pi/skills/<slug>/`
each turn alongside the repo's versioned skills. Imported from GitHub via
`Agent::SkillImporter` / `Agent::SkillMarketplace`.

```ruby
belongs_to :team
belongs_to :created_by, class_name: "User", optional: true
belongs_to :updated_by, class_name: "User", optional: true
belongs_to :proposed_by, class_name: "User", optional: true  # memory review's proposal; cleared on enable
# slug (unique per team), description, content_cache, metadata (jsonb),
# enabled.
scope :visible_to, ->(user)   # team skills plus that user's own proposals
scope :proposals_of, ->(user)
def proposal?
def status                    # "proposed" / "enabled" / "disabled"
```

## Invitation

Invite-only registration: a pending membership offer to an email.

```ruby
belongs_to :team
belongs_to :invited_by, class_name: "User"
enum :role, { member: 0, admin: 1, owner: 2 }
# email, token (unique), expires_at, accepted_at. Unique on
# (team, email) while unaccepted.
```

## ArtifactShare

A public link for one artifact blob. The share unit is the **blob** (its
content), so it stores no message/conversation reference — `team_id` is
denormalized at create time and carries ownership from then on.

```ruby
belongs_to :team
belongs_to :blob, class_name: "ActiveStorage::Blob"   # unique index on blob_id
belongs_to :created_by, class_name: "User"

# token — the public URL handle, generated before_create.

scope :minted_by,     ->(user) { where(created_by: user) }
scope :accessible_to, ->(user) { … }  # only shares whose blob is an artifact
                                      # of a conversation the viewer can open

# share_blob!(blob:, message:, user:) — idempotent and race-safe:
#   create_or_find_by! on the unique blob_id index.
```

## McpOauthClient

Dynamic Client Registration record per MCP issuer — the fallback for servers
without Client ID Metadata Document support (the DCR spike, #36) —
one row per `issuer`, holding the registered `client_id` / `client_secret`
and the raw `registration` response. Distinct from `OauthGrant` (per-user
tokens) and provider apps (static OAuth app config).

## Read models (no table)

`Board`, `BoardPresence`, and `Sharing` live in `app/models/` but back
**no table** — pure per-request projections that never write state.
`Board` and `BoardPresence` project `WorkflowRun` / `Task` state for the
cross-project run board (`BoardController`); both take
`(team:, user:, scope:, project_ids:)` and read from
`Conversation.board_visible`, so the grid and the actor rail share one
visibility definition.

### Board

```ruby
COLUMNS         = %i[queued running awaiting_approval awaiting_local done]
SCOPES          = %i[all mine needs_me]
DONE_WINDOWS    = { "24h" => 24.hours, "7d" => 7.days, "2w" => 2.weeks,
                    "1m" => 1.month, "all" => nil }   # nil lifts the age bound
# COLUMN_FOR_STATUS maps the 8 WorkflowRun statuses onto the 5 columns
# (pending+running → running; completed/failed/cancelled → done).

Board.for(team:, user:, scope: :all, project_ids: [], window: 24.hours)
def lanes            # [Lane(project:, columns:)], ordered by each
                     #   project's most-recent run; "no project" lane last
def column_totals    # run count per column, summed across lanes
def needs_you_count  # visible runs awaiting_approval / awaiting_local
```

Active-status runs always show; terminal runs are bounded by `window`
(except `scope: :needs_me`, which lists only awaiting runs).

### BoardPresence

```ruby
ONLINE_WINDOW = 2.minutes   # bridge_seen_at newer than this → online

Person  = Struct(:member, :gate_ref, :gate_count) { def idle? = gate_count.zero? }
Machine = Struct(:owner, :client, :online, :seen_at, :task_ref) { def online? = online }

def people     # all team members, those with an open gate first
def machines   # members who minted a bridge token, online first
def online_count
```

Presence is deliberately **coarse** — one heartbeat per bridge session,
so a machine is only online vs stale, never per-worker. The roster
(people + machines) stays team-wide; only what each is shown *doing*
(open gates, the delegated `Task#ref` they hold) narrows to the filters,
and a private run's ref never leaks to a viewer who can't see it.

### Sharing

The Sharing page's read model: a team's public shares, scoped like the
chats sidebar.

```ruby
Sharing.for(team:, user:, scope: :mine, kind: :all)
# scope — :mine (what the viewer created; every card revocable) or
#         :team (what teammates expose from conversations the viewer may open)
# kind  — :all / :chats / :artifacts
def items  # one stream, newest first — shared Conversations and
           # ArtifactShares interleaved in the order they were shared
```
