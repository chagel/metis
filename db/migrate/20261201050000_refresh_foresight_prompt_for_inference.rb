# Foresight now infers from connectors, memories and recent chats, not only
# directions. Move routines still on a shipped prompt to the new one; a prompt
# the user edited is left alone.
class RefreshForesightPromptForInference < ActiveRecord::Migration[8.1]
  ORIGINAL = <<~MD
    Foresight run. Work out what I'm likely to need soon and have it ready.

    1. Call metis_list_directions. Read my goal and commitment memories in your context too.
    2. For each active direction: research what's new since it was last explored, then
       call metis_update_direction with your current view and open questions. Look for
       evidence against your current view as well as for it.
    3. Pick at most 3 things I'll probably need in the next few days that you can
       do now: a draft, a summary, a review, a plan. Do the work, then record each with
       metis_record_hunch: what it is, the finished work, why now, and the sources.
       Only record a hunch you'd rate at least medium impact and can back with evidence.
    4. Don't send, post or change anything outside Metis.

    Reply with a few bullets: what you explored and which hunches you recorded. If nothing
    was worth preparing, say why and record none.
  MD

  SLICE3 = <<~MD
    Foresight run. Work out what I'm likely to need soon and have it ready.

    1. Call metis_list_directions. Read my goal and commitment memories in your context too.
    2. For each active direction: research what's new since it was last explored, then
       call metis_update_direction with your current view and open questions. Look for
       evidence against your current view as well as for it.
    3. Pick at most 3 things I'll probably need in the next few days that you can
       do now: a draft, a summary, a review, a plan. Do the work, then record each with
       metis_record_hunch: what it is, the finished work, why now, and the sources.
       Only record a hunch you'd rate at least medium impact and can back with evidence.
       If one of the team's workflows would do it better as a run, prepare its input and
       attach it as the hunch's action instead; I start it with Do it.
    4. Don't send, post or change anything outside Metis.

    Reply with a few bullets: what you explored and which hunches you recorded. If nothing
    was worth preparing, say why and record none.
  MD

  PAUSE = <<~MD
    Foresight run. Work out what I'm likely to need soon and have it ready.

    1. Call metis_list_directions. Read my goal and commitment memories in your context too.
    2. For each active direction: research what's new since it was last explored, then
       call metis_update_direction with your current view and open questions. Look for
       evidence against your current view as well as for it. If a direction has turned up
       nothing new across several runs, call metis_pause_direction with why.
    3. Pick at most 3 things I'll probably need in the next few days that you can
       do now: a draft, a summary, a review, a plan. Do the work, then record each with
       metis_record_hunch: what it is, the finished work, why now, and the sources.
       Only record a hunch you'd rate at least medium impact and can back with evidence.
       If one of the team's workflows would do it better as a run, prepare its input and
       attach it as the hunch's action instead; I start it with Do it.
    4. Don't send, post or change anything outside Metis.

    Reply with a few bullets: what you explored and which hunches you recorded. If nothing
    was worth preparing, say why and record none.
  MD

  NEW = <<~MD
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
    4. Pick at most 3 things I'll probably need in the next few days that you can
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

  def up = [ ORIGINAL, SLICE3, PAUSE ].each { swap(it, NEW) }
  def down = swap(NEW, PAUSE)

  private

  def swap(from, to)
    execute <<~SQL
      UPDATE routines SET prompt = #{connection.quote(to)}, updated_at = NOW()
      WHERE trigger_config->>'purpose' = 'foresight' AND prompt = #{connection.quote(from)}
    SQL
  end
end
