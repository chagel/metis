# Logs the last 90 days of what Metis already did before the decision log
# existed (review memory writes, hunches, workflow gates, open skill
# proposals), with the outcomes those records already show. Skips anything
# already logged, so it's safe to run again. It uses the live models, so it
# runs after every migration they read (autonomies, decisions.params, hunches.action).
class BackfillDecisionsOnCurrentSchema < ActiveRecord::Migration[8.1]
  def up
    since = Decision::RETENTION.ago
    MemoryChange.by_review.where(created_at: since..).includes(:user, :team, :conversation).find_each { backfill_memory_write(it) }
    Hunch.where(created_at: since..).includes(:user, :team, :conversation).find_each { backfill_hunch(it) }
    Task.approval.where(status: :awaiting_approval).or(Task.approval.where(decided_at: since..))
        .includes(workflow_run: [ :team, { conversation: :user } ]).find_each { backfill_gate(it) }
    Skill.where.not(proposed_by_id: nil).includes(:proposed_by, :team).find_each { backfill_proposal(it) }
  end

  def down; end

  private

  # An edit or forget already made is settled now; kept waits for the window to pass.
  def backfill_memory_write(change)
    decision = unlogged(change) && change.log_decision(at: change.created_at) or return
    window_end = [ decision.undo_until, Time.current ].min
    outcome = user_reaction(change, window_end) || (:accepted_unchanged if decision.undo_until.past?)
    settle(decision, outcome, at: window_end) if outcome
  end

  # What the user did to the memory inside the window, if anything.
  def user_reaction(change, window_end)
    return if change.forgotten?

    later = MemoryChange.by_user.where(user_id: change.user_id, team_id: change.team_id, created_at: change.created_at..window_end)
    if change.user_memory_id
      :accepted_edited if later.exists?(user_memory_id: change.user_memory_id)
    elsif later.forgotten.any? { it.before.to_h["content"] == change.after.to_h["content"] }
      :undone
    end
  end

  def backfill_hunch(hunch)
    decision = unlogged(hunch) && hunch.log_decision(at: hunch.created_at) or return
    outcome = Hunch::OUTCOMES[hunch.status] || (:expired if hunch.expired?)
    settle(decision, outcome, at: hunch.outcome_at || hunch.updated_at) if outcome
  end

  def backfill_gate(task)
    at = task.decided_at || task.updated_at
    decision = unlogged(task) && task.log_gate_decision(at: at) or return
    outcome = Task::GATE_OUTCOMES[task.status] unless task.awaiting_approval?
    settle(decision, outcome, at: at) if outcome
  end

  def backfill_proposal(skill)
    skill.log_proposal(at: skill.created_at) if unlogged(skill)
  end

  def unlogged(subject) = !Decision.about(subject).exists?

  def settle(decision, outcome, at:)
    decision.update_columns(outcome: Decision.outcomes.fetch(outcome), outcome_at: at)
  end
end
