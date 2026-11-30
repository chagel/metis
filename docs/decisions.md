# Decisions

The decision log is P4's foundation (the decision ladder): every time Metis
prepares, proposes or does something for a user on its own, it records a
`Decision` with why, the evidence, and, once settled, what the user did about
it. Scope is per user per team, like memory. Slice 2 adds Undo for actions
taken with an undo window.

## Kinds

`DecisionKind` (code, not the database) names each kind of action, the level
it starts at, and its window (risk tiers arrive with promotion, slice 4):

| Kind | Logged when | Level | Settles |
| --- | --- | --- | --- |
| `memory.write` | The nightly review creates, edits or forgets a memory (`MemoryChange` by `review`) | act with undo, 1-day window | The user forgetting the memory inside the window = undone, editing it = edited, both settled as they happen; still open when the window ends = kept (`Decision.settle_due!`, hourly) |
| `hunch.prepare` | Foresight records a hunch | prepare | Used = kept, dismissed = rejected, expired = expired |
| `skill.publish` | The review proposes a skill (`metis_propose_skill`) | propose | Enabled = kept; deleted = rejected |
| `workflow.gate` | A step parks at an approval gate | propose | Approve = kept, request changes = edited, reject = rejected |
| `workflow.start` | Foresight records a hunch with a workflow to start (logged instead of `hunch.prepare`) | propose | Do it = kept, continued in chat = edited, dismissed = rejected, expired = expired |

Levels: `prepare`, `propose`, `act_with_undo`, `act_silently`. Status:
`proposed` (waiting for the user) or `done` (acted, or work prepared). Outcome:
`accepted_unchanged`, `accepted_edited`, `rejected`, `undone`, `expired`.

## Model

`Decision` (team + user): `kind`, `level`, `status`, `outcome`, `summary` and
`rationale` (encrypted), `evidence` (`[{ title, url }]`), `subject_gid` (the
GlobalID of the record it's about — a pointer, not a polymorphic owner),
`conversation` (the run that decided it), `decided_at`, `undo_until`,
`outcome_at`. Summaries are written in the user's language
(`Decision.summary_for`). `Decision.record!` never raises: a logging failure is reported,
the action goes on. Settled decisions are pruned after 90 days
(`Decision.prune!`, daily).

## Undo

An action at act with undo (today: the review's memory writes) can be undone
until `undo_until`: **Undo** on Activity and beside the change on the memory
page (`POST /hunches/activity/:id/undo`). `Decision#undo!` marks it `undone`
and has the subject reverse it in one transaction: `MemoryChange#undo!`
forgets a memory the review created, restores the `before` snapshot of one it
edited, and re-creates one it forgot, each as a user change with the reason
"Undid the memory review". Only the memory's latest change can be undone;
an older one is refused rather than dropping what came after.

## Backfill

`BackfillDecisions` (a data migration) logged the 90 days before the log
existed: review writes (settled from what the user did in the window),
hunches, workflow gates and open skill proposals, skipping anything already
logged.

## Surface

**Activity** on the Hunches tab (`/hunches/activity`, `DecisionsController`):
every decision newest first, 50 a page with an Older link, with its kind, level, why, sources, a link to the run, and its outcome,
plus the last 30 days' outcome counts.

## Proposals with actions

A hunch can carry an `action` (encrypted JSON on `hunches.action`), making it a
proposal: Foresight passes `action: { kind: "workflow.start", workflow, project?,
input? }` to `metis_record_hunch`, and `Agent::ForesightManager` checks the
workflow is enabled and a project resolves, storing their ids. The card says
what Do it will start, shows the input, and offers **Do it** and **Edit in
chat** (whose prompt carries the same workflow, project and input);
`Hunch#do_it!` starts the run (`WorkflowRun.start`, autostart, with the
prepared input) and marks the hunch used, once: it locks the hunch and
rechecks it's still ready. A workflow turned off or a project
deleted since refuses with nothing started (`Hunch::CannotAct`). Foresight
can't start a run itself, so every proposal waits for the user.

## Not yet

Per-kind levels with promotion and demotion (an undo moving a kind down a
level; a level check before HostBridge acts), `skill.publish` and
`routine.change` as hunch actions, and external actions: slices 4–5 of the P4
spec.
