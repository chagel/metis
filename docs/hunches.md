# Hunches

A **hunch** is a guess at what a user will need soon, with the work already
done: meeting prep, a draft reply, a research summary, a review, a plan.
Metis forms hunches on its own each morning by working out where the user is
heading: from their memories, recent chats, the connectors its routine is
granted (calendar, email, issues, docs) and their **directions**, and puts
them on the **Hunches** page (`/hunches`),
where the user continues each in chat, marks it useful, or dismisses it. Those outcomes are the
measure of whether Metis is one step ahead. This is P3 slice 1 (issue #246).

## Directions

A `Direction` (team + user, personal only) is something the user asked Metis
to follow: "keep me current on proactive agents", "watch our payments
service". It holds a `title` and `brief` (what to follow and why), plus the
state Metis keeps: `view` (current understanding, rewritten each run),
`open_questions`, `last_explored_at`, and `status` (`active` | `paused`).
Up to `Direction::MAX_PER_USER` (10) per user per team.

Managed on the Hunches tab (add from the sidebar's +; pause or delete in a
selected direction's header, `DirectionsController`), or from chat: the
agent's `metis_add_direction` adds one when the user asks to follow something.

## Foresight

`Foresight` (`app/services/foresight.rb`) owns a per-user "Foresight"
routine, the same pattern as `MemoryReview`: an ordinary personal routine
marked `trigger_config["purpose"] = "foresight"`, created with the user's
first direction, firing daily at 06:00 in the user's zone. Its prompt has
the agent:

1. call `metis_list_directions`: the directions, the hunches already waiting
   (`ready_hunches`) and the titles of the user's chats from the last two
   weeks (`recent_chats`, `Conversation.recent_chat_titles`); its memories are
   already in context;
2. read what its granted connectors reach for the next few days (calendar,
   email, issues, docs) and, with the memories and recent chats, work out
   where the user is heading, including things no direction covers;
3. research each active direction and record its view, open questions and
   whether it found anything new (`metis_update_direction`), looking for
   evidence against the current view too;
4. do the work for at most `Hunch::MAX_PER_RUN` (3) things the user will
   probably need, recording each with `metis_record_hunch`. A hunch needs
   evidence (the event, thread, issue or page); it links a `direction_id` or a
   goal or commitment `memory_id` when one prompted it.

Directions are for the outside world the user wants watched, which isn't in
their data; inference covers what is. Connector access is exactly what the
routine is granted on its form: no grant, no connector.

`Routine#fire_scheduled!` skips a night with nothing to read: no granted
connectors, no active directions and no goal or commitment memories
(`Foresight.activity?`). **Read my mind** on the
Hunches page fires it immediately.

**Due dates.** A commitment or goal can carry `due_on` (the memory tools'
`due`, or the date field on the memory page). `PrepareDueCommitmentsJob`
(hourly) fires Foresight once for a memory due today or tomorrow in the
Foresight routine's zone, from 8am, with a note focusing it on that memory, so its hunch
cites it. Saving a dated commitment or goal creates the Foresight routine if the user
has none (a paused one stays paused). `prepared_for_due_on` makes it once per due date: moving the date
makes it eligible again. It skips a paused or deleted routine (unmarked, so a
resumed one can still prepare it), a memory that already has a ready hunch,
and a spent `UnattendedBudget` (marked, not retried).

Every foresight fire is an unattended run (`docs/unattended-runs.md`). It
starts with no grants, so it researches with web search and fetch only;
grant it connectors on its routine form if a direction needs them. Only a
foresight run may call `update_direction`, `pause_direction` and `record_hunch`
unattended (`Foresight::WRITE_OPS`); adding a direction is a chat action.

**Setting a hunch aside.** `metis_list_directions` also returns
`ready_hunches`. When one is clearly outdated or already done, Foresight calls
`metis_dismiss_hunch` with why. Below acting (`hunch.dismiss` starts at
propose) the card shows "Metis suggests setting this aside" with Set aside /
Keep; at act with undo Foresight sets it aside itself. A set-aside hunch has
status `set_aside` with the reason in `dismiss_reason`; it shows in History
but the hunch measures (used / dismissed / expired, share used, the memory
report) leave it out. Undo makes it ready again (`Hunch#undo!`).

**Pausing a direction.** `metis_update_direction` takes `found_new`; a quiet
fire adds its conversation id to the direction's `quiet_fires` (a set, so a
fire counts once however its updates interleave with another's; `quiet_runs`
is its size) and a finding clears it (`found_in` keeps a later quiet update
from that fire from counting), so the count carries across runs. Once it
reaches `Direction::QUIET_RUNS_TO_PAUSE` (3), Foresight may call
`metis_pause_direction` with why; the host refuses before that. Below acting
(`direction.pause` starts at propose) that's a suggestion, shown in the
direction's header with Apply / Dismiss; at act with undo it pauses the
direction itself, and resuming it within a day undoes the pause
(`docs/decisions.md`).
Runs count against `UnattendedBudget`.

## Hunch

`Hunch` (team + user): `title`, `body` (encrypted Markdown, the finished
work), `why_now`, `evidence` (`[{ title, url }]`, http(s) only), `impact`
and `confidence` (`low` | `medium` | `high`), optional `direction` and
`source_memory`, and the `conversation` of the run that made it.
`Agent::ForesightManager#record` refuses a hunch without evidence, below
medium impact, or past the per-run cap. A hunch may carry an `action` (a
workflow to start), which makes it a proposal with **Do it** on its card
(`docs/decisions.md`).

## The Hunches tab

`/hunches` has its own sidebar (`hunches/_nav`): **Ready** (hunches waiting
for you, with a count), **History** (past hunches and their outcomes), then
**Directions**, each with its ready count and when it was last explored (+
in the group header adds one inline). A hunch from a goal or commitment has
no direction; its card names the memory instead ("Goal: …").

The tab's ready count and the Ready / direction lists update live: a hunch's
creation or status change re-renders the badge over the user's sidebar
stream (`Hunch.broadcast_badge`, also after `expire_stale!`), and a new hunch
is prepended to an open Ready or direction list (`[user, team, :hunches]`).

The home page (`/`) shows the top three ready hunches under the composer,
highest impact then newest (`Hunch.best_first`), as compact cards with
Continue in chat and Dismiss. Useful stays on the full card, where the work
can be read: a card's title opens it on the tab (`/hunches?highlight=<id>`),
expanded and highlighted. It isn't live; it's read on each visit,
and continuing a hunch hides the list.

A chat continued from a hunch opens with it as its first message. When the
user types something, the hunch is a Markdown quote above their words, with a
line saying to use it only where they refer to it (`Hunch#prompt`).

`status` is the outcome: `ready`, then `used` (Useful, or the first message
of a chat continued from it), `dismissed` (with an optional reason), or `expired` (left `ready` for
`Hunch::TTL`, 14 days; `Hunch.expire_stale!` runs hourly from
`config/recurring.yml`).

## Measures

- Per direction, in its header on the Hunches tab: used, dismissed,
  and total hunches.
- Quality: used hunches whose chat then got a correction (`Message#corrected_at`,
  recorded by `metis_note_correction`) were close but not right; the rest
  were right as prepared. Not surfaced yet.
- On History (`Hunch.outcome_stats`): used / dismissed / expired counts, the
  share used, and cost per used hunch, which is every foresight run's
  `Message#cost` divided by hunches used. Fired runs carry their routine's
  purpose in `settings["purpose"]` (`Conversation.purpose_runs`), so runs from
  a deleted routine still count. A run with an unpriced reply leaves the cost
  out rather than counting it as zero.

## Known gaps

- Network egress is open (P2 PR B parked). A foresight run reads the open
  web and sees the user's memories, so a hijacked run could send memories to
  an outside host. Accepted for this slice.
- Not yet: event triggers, notifications, an exploration share,
  value-of-information scoring, team-shared directions.
