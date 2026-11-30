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
| `hunch.dismiss` | Foresight sets aside, or suggests setting aside, a ready hunch that's outdated or done (`metis_dismiss_hunch`) | propose (climbs to act with undo), 1-day window | Set aside = kept, Keep = rejected, past the window = expired; once acting, Undo = undone (the hunch is ready again and its own decision reopens). A set-aside hunch is `set_aside`, outside the hunch measures |
| `direction.pause` | Foresight pauses, or suggests pausing, a direction that keeps finding nothing (`metis_pause_direction`) | propose (climbs to act with undo), 1-day window | Apply = kept, Dismiss = rejected, past the window = expired; once acting, resuming it within the window (or Undo) = undone |

Levels: `prepare`, `propose`, `act_with_undo`, `act_silently`. Status:
`proposed` (waiting for the user) or `done` (acted, or work prepared). Outcome:
`accepted_unchanged`, `accepted_edited`, `rejected`, `undone`, `expired`.

## Model

`Decision` (team + user): `kind`, `level`, `status`, `outcome`, `summary` and
`rationale` (encrypted), `evidence` (`[{ title, url }]`), `subject_gid` (the
GlobalID of the record it's about — a pointer, not a polymorphic owner),
`conversation` (the run that decided it), `params` (encrypted JSON, what a
suggestion would do), `decided_at`, `undo_until` (end of the kind's window:
to undo an action, or apply a suggestion), `outcome_at`. Summaries are written in the user's language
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

## Levels

`Autonomy` (team + user + kind, unique) holds a kind's `level` and `streak`;
no row means the kind's starting level (`Autonomy.level_for`). Every decision
is logged at the kind's current level. When a decision settles
(`after_update_commit`, so every settle path goes through `update!`),
`Autonomy.tally!` counts it, but only if it was decided at the current level:

- kept adds one to the streak; edited resets it; expired leaves it;
- undone or rejected at an acting level drops the kind one level at once and
  resets the streak; rejected at propose only resets the streak.

An undo or reject that demotes stamps the decision's `moved_to`, and Activity
says so ("Moved back to Proposed after you undid this").

**Promotion.** A kind that can climb has a streak (kept outcomes in a row at
its level) and a ceiling in `DecisionKind`. `memory.write` and
`direction.pause` and `hunch.dismiss` climb (streak 5, up to act with undo); workflow and skill kinds stay at propose until
they have an acting handler, and act silently waits for notifications. Once a
kind's streak is reached the home page shows one promotion card
(`Autonomy.promotable`): **Yes** (`Autonomy#accept!`, which rechecks the offer
under the row lock and refuses a lapsed one) moves it up a level and resets the streak,
**Not now** snoozes it 30 days (`snoozed_until`), **Never** caps it at its
current level (`cap`). `/settings/autonomy` (`Settings::AutonomiesController`)
lists each climbing kind with its level and streak, and Move up / Move down /
Never / Allow again. The agent is told when the review's writes are
suggestions (`Agent::Identity`, unattended block).

**The review at propose.** Once an undo drops `memory.write` to propose, the
nightly review's `metis_remember` / `metis_update_memory` / `metis_forget`
change nothing: `Agent::MemoryManager` logs each as a proposed decision with
`params` (`op`: the change it would record, `memory_id`, `change_id` of the
memory as read under its row lock, `attrs` for a new memory, `changes` as
`[from, to]` per field for an edit) and tells the agent it was suggested. Each
suggestion shows the fields it would change; Apply changes only those.
Suggestions are listed on the memory page and on Activity with **Apply** and
**Dismiss** (`POST /hunches/activity/:id/apply|dismiss`). `Decision#apply!`
makes the change as the user's (`UserMemory.apply_suggestion!`), refusing one
for a memory gone or edited since; Apply is kept, Dismiss rejected, and a
suggestion left past the kind's window expires (`settle_due!`). Chat memory
writes are the user's own and never suggested.

## Backfill

`BackfillDecisionsOnCurrentSchema` (a data migration) logs the 90 days before
the log existed: review writes (settled from what the user did in the window),
hunches, workflow gates and open skill proposals, skipping anything already
logged. It uses the live models, so it runs after every migration they read;
the original `BackfillDecisions` is now a no-op (an upgrade from before the log
ran it before `autonomies` existed). A data migration that uses live models
must come after any schema change they depend on.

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

Acting handlers for `workflow.start` (start the run, Undo cancels it) and
`skill.publish`, so they can climb; act silently; `routine.change` as a hunch
action; team admin caps; and external actions (slice 5, after P2 PR B).
