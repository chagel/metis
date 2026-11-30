# How far one user lets Metis act on one kind of action in one team: its
# level on the decision ladder and the streak of kept outcomes toward the
# next. No row means the kind's starting level (docs/decisions.md).
class Autonomy < ApplicationRecord
  enum :level, DecisionKind::LEVELS

  belongs_to :team
  belongs_to :user

  validates :kind, inclusion: { in: DecisionKind::ALL.keys }

  scope :for, ->(user, team) { where(user: user, team: team) }

  def self.level_for(user, team, kind)
    self.for(user, team).find_by(kind: kind)&.level&.to_sym || DecisionKind.fetch(kind).start
  end

  def self.acts?(user, team, kind) = DecisionKind.acting?(level_for(user, team, kind))

  # A settled decision moves its kind's streak, or drops an acting kind a level.
  def self.tally!(decision)
    scope = self.for(decision.user, decision.team)
    autonomy = scope.find_by(kind: decision.kind) ||
      scope.create_or_find_by!(kind: decision.kind) { it.level = DecisionKind.fetch(decision.kind).start }
    autonomy.with_lock { autonomy.tally(decision) }
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
    nil
  end

  # Only outcomes at the current level count; one from before a demotion doesn't demote again.
  def tally(decision)
    return unless decision.level == level

    case decision.outcome
    when "accepted_unchanged" then update!(streak: streak + 1)
    when "accepted_edited" then update!(streak: 0)
    when "undone", "rejected"
      if DecisionKind.acting?(level)
        update!(level: level_value - 1, streak: 0, changed_at: Time.current)
      else
        update!(streak: 0)
      end
    end
  end

  private

  def level_value = self.class.levels.fetch(level)
end
