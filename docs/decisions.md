# Decisions

The decision log is P4's foundation (the decision ladder): every time Metis
prepares, proposes or does something for a user on its own, it records a
`Decision` with why, the evidence, and, once settled, what the user did about
it. Scope is per user per team, like memory. Slice 1 only records; nothing
acts differently yet.

## Kinds

`DecisionKind` (code, not the database) names each kind of action, the level
it starts at, and its window (risk tiers arrive with promotion, slice 4):

| Kind | Logged when | Level | Settles |
| --- | --- | --- | --- |
| `memory.write` | The nightly review creates, edits or forgets a memory (`MemoryChange` by `review`) | act with undo, 1-day window | After the window (`Decision.settle_due!`, hourly): the memory forgotten since = undone, edited by the user = edited, else kept |
| `hunch.prepare` | Foresight records a hunch | prepare | Used = kept, dismissed = rejected, expired = expired |
| `skill.publish` | The review proposes a skill (`metis_propose_skill`) | propose | Enabled = kept; deleted = rejected |
| `workflow.gate` | A step parks at an approval gate | propose | Approve = kept, request changes = edited, reject = rejected |

Levels: `prepare`, `propose`, `act_with_undo`, `act_silently`. Status:
`proposed` (waiting for the user) or `done` (acted, or work prepared). Outcome:
`accepted_unchanged`, `accepted_edited`, `rejected`, `undone`, `expired`.

## Model

`Decision` (team + user): `kind`, `level`, `status`, `outcome`, `summary` and
`rationale` (encrypted), `evidence` (`[{ title, url }]`), `subject_gid` (the
GlobalID of the record it's about — a pointer, not a polymorphic owner),
`conversation` (the run that decided it), `decided_at`, `undo_until`,
`outcome_at`. Summaries are written in the user's language
(`Decision.summary_for`). A subject can answer its own outcome when its window
ends (`MemoryChange#decision_outcome`). `Decision.record!` never raises: a logging failure is reported,
the action goes on. Settled decisions are pruned after 90 days
(`Decision.prune!`, daily).

## Surface

**Activity** on the Hunches tab (`/hunches/activity`): every decision newest
first, with its kind, level, why, sources, a link to the run, and its outcome,
plus the last 30 days' outcome counts.

## Not yet

Undo, proposals with actions, per-kind levels with promotion and demotion,
and external actions: slices 2–5 of the P4 spec.
