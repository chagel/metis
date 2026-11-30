# How far one user lets Metis act on one kind of action in one team: its
# level on the decision ladder and the streak of kept outcomes toward the
# next. No row means the kind's starting level (docs/decisions.md).
class Autonomy < ApplicationRecord
  SNOOZE = 30.days

  enum :level, DecisionKind::LEVELS
  enum :cap, DecisionKind::LEVELS, prefix: true

  belongs_to :team
  belongs_to :user

  validates :kind, inclusion: { in: DecisionKind::ALL.keys }

  scope :for, ->(user, team) { where(user: user, team: team) }

  def self.level_for(user, team, kind)
    self.for(user, team).find_by(kind: kind)&.level&.to_sym || DecisionKind.fetch(kind).start
  end

  def self.acts?(user, team, kind) = DecisionKind.acting?(level_for(user, team, kind))

  def self.fetch(user, team, kind)
    scope = self.for(user, team)
    scope.find_by(kind: kind) || scope.create_or_find_by!(kind: kind) { it.level = DecisionKind.fetch(kind).start }
  end

  def self.promotable(user, team) = self.for(user, team).order(:id).select(&:promotable?)

  # A settled decision moves its kind's streak, or drops an acting kind a level.
  def self.tally!(decision)
    autonomy = fetch(decision.user, decision.team, decision.kind)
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
        decision.update_column(:moved_to, level)
      else
        update!(streak: 0)
      end
    end
  end

  def info = DecisionKind.fetch(kind)

  def can_promote? = level_value < [ DecisionKind::LEVELS.fetch(info.ceiling), cap && self.class.caps[cap] ].compact.min
  def can_lower? = DecisionKind.acting?(level)
  def promotable? = info.climbs? && streak >= info.streak && can_promote? && !snoozed_until&.future?

  def promote! = (update!(level: level_value + 1, streak: 0, snoozed_until: nil, changed_at: Time.current) if can_promote?)
  # The home card's Yes: only while the offer still stands, unlike settings' Move up.
  def accept! = with_lock { promotable? && promote! }
  def lower! = (update!(level: level_value - 1, streak: 0, changed_at: Time.current) if can_lower?)
  def snooze! = update!(snoozed_until: SNOOZE.from_now)
  def never! = update!(cap: level)
  def allow! = update!(cap: nil)

  private

  def level_value = self.class.levels.fetch(level)
end
