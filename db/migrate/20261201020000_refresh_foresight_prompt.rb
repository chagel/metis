# Foresight routines store their prompt at creation. Move the ones still on a
# shipped prompt (the original, or slice 3's with workflow actions, which had
# no refresh of its own) to the new one (also: pause a direction that keeps
# finding nothing); a prompt the user edited is left alone.
class RefreshForesightPrompt < ActiveRecord::Migration[8.1]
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

  OLD = <<~MD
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

  NEW = <<~MD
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

  def up = [ ORIGINAL, OLD ].each { swap(it, NEW) }
  def down = swap(NEW, OLD)

  private

  def swap(from, to)
    execute <<~SQL
      UPDATE routines SET prompt = #{connection.quote(to)}, updated_at = NOW()
      WHERE trigger_config->>'purpose' = 'foresight' AND prompt = #{connection.quote(from)}
    SQL
  end
end
