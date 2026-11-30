# One change to a user's memory: what it was before and after, who made it
# (the nightly review, a chat, or the user) and why. Shown on the memory page
# so consolidation is never silent. Snapshots outlive a forgotten memory.
class MemoryChange < ApplicationRecord
  RETENTION = 90.days

  enum :action, { created: 0, updated: 1, forgotten: 2 }
  enum :actor, { review: 0, chat: 1, user: 2, system: 3 }, prefix: :by

  belongs_to :team
  belongs_to :user
  belongs_to :user_memory, optional: true
  belongs_to :conversation, optional: true

  serialize :before, coder: JSON
  serialize :after, coder: JSON
  encrypts :before, :after, :reason

  after_create_commit :log_decision, if: :by_review?

  scope :for, ->(user, team) { where(user: user, team: team) }
  scope :recent, -> { where(created_at: RETENTION.ago..).order(created_at: :desc, id: :desc) }

  def self.record!(memory, action)
    gone = action == :forgotten
    create!(
      team_id: memory.team_id, user_id: memory.user_id, user_memory: (memory unless gone), action: action,
      actor: memory.change_actor || :system, conversation: memory.change_conversation, reason: memory.change_reason.to_s.strip.presence,
      before: { created: nil, updated: memory.snapshot_before_save, forgotten: memory.snapshot }[action],
      after: (memory.snapshot unless gone)
    )
  end

  def self.prune! = where(created_at: ...RETENTION.ago).delete_all

  def self.summary(user, action, content)
    Decision.summary_for(user) do
      I18n.t("decisions.summary.memory", action: I18n.t("settings.memories.change.actions.#{action}"), content: content)
    end
  end

  def log_decision(at: Time.current)
    Decision.record!("memory.write", subject: self, user: user, team: team, conversation: conversation, rationale: reason,
                     summary: self.class.summary(user, action, (after || before).to_h["content"]), at: at)
  end

  # Reverses this review change on the user's behalf (Decision#undo!).
  def undo!
    memory = forgotten? ? UserMemory.new(user: user, team: team) : latest_memory
    memory.changed_by(:user, reason: I18n.t("decisions.undo.reason"))
    created? ? memory.destroy! : memory.update!(before.to_h.slice(*UserMemory::SNAPSHOT))
  end

  private

  # Only the latest change rewinds cleanly; undoing an older one would drop what came after.
  def latest_memory
    memory = UserMemory.lock.find_by(id: user_memory_id) or raise Decision::CannotUndo, I18n.t("decisions.undo.gone")
    raise Decision::CannotUndo, I18n.t("decisions.undo.superseded") unless memory.memory_changes.pick(:id) == id

    memory
  end
end
