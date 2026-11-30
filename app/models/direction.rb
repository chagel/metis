# Something a user asked Metis to follow ("keep me current on proactive
# agents"). The nightly foresight run explores it, keeps its view and open
# questions current, and records hunches from it. See docs/hunches.md.
class Direction < ApplicationRecord
  MAX_PER_USER = 10
  QUIET_RUNS_TO_PAUSE = 3

  enum :status, { active: 0, paused: 1 }

  belongs_to :team
  belongs_to :user
  has_many :hunches, dependent: :nullify

  encrypts :brief, :view

  normalizes :title, with: ->(title) { title.to_s.strip }

  validates :title, presence: true, length: { maximum: 120 }
  validate :under_cap, on: :create

  after_create_commit :ensure_foresight
  after_update_commit :undo_pause, if: -> { saved_change_to_status? && active? }

  scope :for, ->(user, team) { where(user: user, team: team) }

  # Fires in a row that found nothing new, each counted once however their updates interleave.
  def quiet_runs = quiet_fires.size

  def self.apply_suggestion!(decision)
    direction = self.for(decision.user, decision.team).lock.find_by(id: decision.params["direction_id"])
    raise Decision::CannotApply, I18n.t("decisions.apply.not_active") unless direction&.active?

    direction.update!(status: :paused)
  end

  # Reverses Metis pausing it (Decision#undo!).
  def undo!
    raise Decision::CannotUndo, I18n.t("decisions.undo.not_paused") unless paused?

    update!(status: :active)
  end

  private

  # Resuming it yourself while Metis's pause can still be undone is the undo.
  def undo_pause
    Decision.undoable.about(self).find_each { it.update!(outcome: :undone, outcome_at: Time.current) }
  end

  def under_cap
    return unless Direction.for(user, team).count >= MAX_PER_USER

    errors.add(:base, :cap_reached, count: MAX_PER_USER)
  end

  def ensure_foresight
    Foresight.ensure_for(user, team)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
  end
end
