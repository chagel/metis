# The per-user "Foresight" routine: one per user per team, created with their
# first direction. Each fire is an ordinary unattended turn that explores the
# user's directions, goals and commitments and records up to
# Hunch::MAX_PER_RUN hunches. Routine#fire_scheduled! skips it when there's
# nothing to follow. See docs/hunches.md.
module Foresight
  extend PurposeRoutine

  PURPOSE = "foresight".freeze
  CRON = "0 6 * * *".freeze
  NAME = "Foresight".freeze
  WRITE_OPS = %w[update_direction pause_direction record_hunch dismiss_hunch].freeze

  PROMPT = <<~MD.freeze
    Foresight run. Work out what I'm likely to need soon and have it ready.

    1. Call metis_list_directions: my directions, the hunches already waiting, and my recent
       chats. Read my memories in your context too: goals, commitments, preferences.
    2. Look at what you can reach for the next few days: my calendar, email, issues and docs,
       if their tools are available to you. With my memories and recent chats, work out what
       I'm heading toward, including things no direction covers.
    3. For each active direction: research what's new since it was last explored, then call
       metis_update_direction with your current view, open questions and whether you found
       anything new. Look for evidence against your current view as well as for it. If a
       direction has turned up nothing new across several runs, call metis_pause_direction
       with why.
    4. Pick at most #{Hunch::MAX_PER_RUN} things I'll probably need in the next few days that you can
       do now: prep for a meeting, a draft reply, a summary, a review, a plan. Do the work,
       then record each with metis_record_hunch: what it is, the finished work, why now, and
       the sources (link the event, thread, issue or page). Pass direction_id or memory_id
       when one prompted it. Only record a hunch you'd rate at least medium impact and can
       back with evidence. Don't repeat one already waiting; set aside a waiting one that's
       outdated or done with metis_dismiss_hunch.
       If one of the team's workflows would do it better as a run, prepare its input and
       attach it as the hunch's action instead; I start it with Do it.
    5. Don't send, post or change anything outside Metis.

    Reply with a few bullets: what you looked at and which hunches you recorded. If nothing
    was worth preparing, say why and record none.
  MD

  def self.activity?(routine)
    routine.granted_connectors.any? ||
      Direction.for(routine.user, routine.team).active.exists? ||
      UserMemory.for(routine.user, routine.team).where(kind: %i[goal commitment]).exists?
  end
end
