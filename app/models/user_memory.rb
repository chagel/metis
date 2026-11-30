# What the agent has learned about a user within one team: recorded by the
# agent's memory tools, shown to every turn by Agent::Identity.
class UserMemory < ApplicationRecord
  MAX_CONTENT = 500
  MAX_PER_USER = 100
  SNAPSHOT = %w[content kind confidence source due_on].freeze
  DATED_KINDS = %w[commitment goal].freeze

  # Who's changing this memory, and why, for its MemoryChange history (see
  # #changed_by). Every write is recorded; one with no actor counts as :system.
  attr_accessor :change_actor, :change_conversation, :change_reason

  enum :kind, { preference: 0, correction: 1, fact: 2, goal: 3, commitment: 4, experience: 5 }
  enum :source, { stated: 0, inferred: 1 }, prefix: true
  enum :confidence, { low: 0, medium: 1, high: 2 }, prefix: true

  belongs_to :team
  belongs_to :user
  belongs_to :source_conversation, class_name: "Conversation", optional: true
  has_many :memory_changes, -> { order(created_at: :desc, id: :desc) }

  encrypts :content

  normalizes :content, with: ->(content) { content.to_s.strip }

  validates :content, presence: true, length: { maximum: MAX_CONTENT }
  validates :due_on, absence: true, unless: :dated?
  validate :under_cap, on: :create

  after_create_commit :ensure_review
  after_save_commit :ensure_foresight, if: -> { due_on && saved_change_to_due_on? }
  after_create { record_change(:created) }
  after_update { record_change(:updated) if saved_changes.keys.intersect?(SNAPSHOT) }
  before_destroy { record_change(:forgotten) }
  before_destroy { @review_change_ids = memory_changes.by_review.ids if change_actor == :user }
  after_update_commit -> { settle_review_writes(memory_changes.by_review.ids, :accepted_edited) },
                      if: -> { change_actor == :user && saved_changes.keys.intersect?(SNAPSHOT) }
  after_destroy_commit -> { settle_review_writes(@review_change_ids, :undone) }, if: -> { @review_change_ids }

  scope :for, ->(user, team) { where(user: user, team: team) }
  scope :newest_first, -> { order(created_at: :desc) }
  scope :ordered, -> { order(:kind, confidence: :desc, created_at: :asc) }
  scope :due_unprepared, -> { where(kind: DATED_KINDS).where.not(due_on: nil).where("prepared_for_due_on IS DISTINCT FROM due_on") }

  def self.available_in?(conversation)
    conversation.workflow_run.nil? && Membership.exists?(team_id: conversation.team_id, user_id: conversation.user_id)
  end

  def changed_by(actor, conversation: nil, reason: nil)
    self.change_actor, self.change_conversation, self.change_reason = actor, conversation, reason
    self
  end

  # A memory change the review suggested, made as the user's; one the memory has moved past is refused.
  def self.apply_suggestion!(decision)
    params = decision.params
    memory =
      if params["op"] == "created"
        new(user: decision.user, team: decision.team)
      else
        found = self.for(decision.user, decision.team).lock.find_by(id: params["memory_id"]) or
          raise Decision::CannotApply, I18n.t("decisions.apply.gone")
        raise Decision::CannotApply, I18n.t("decisions.apply.superseded") if found.memory_changes.pick(:id) != params["change_id"]

        found
      end
    memory.changed_by(:user, reason: I18n.t("decisions.apply.reason"))
    case params["op"]
    when "created" then memory.update!(params["attrs"])
    when "updated" then memory.update!(params["changes"].transform_values(&:last))
    else memory.destroy!
    end
  end

  def confirm!
    changed_by(:user).update!(source: :stated, confidence: :high)
  end

  def forget_by_user! = changed_by(:user).destroy!

  # The user's own wording: as good as stated, and a signal for the review.
  def edit_by_user(attrs)
    changed_by(:user)
    self.content = attrs[:content]
    assign_attributes(source: :stated, confidence: :high, edited_by_user_at: Time.current) if content_changed?
    self.due_on = attrs[:due_on].presence if dated? && attrs.key?(:due_on)
    save
  end

  def dated? = kind.in?(DATED_KINDS)

  def snapshot = SNAPSHOT.index_with { public_send(it) }

  def snapshot_before_save = snapshot.merge(saved_changes.slice(*SNAPSHOT).transform_values(&:first))

  private

  # The user editing or forgetting what the review wrote, inside its window, answers that decision.
  def settle_review_writes(change_ids, outcome)
    Decision.settle_all!(change_ids.map { MemoryChange.new(id: it) }, outcome, in_window: true)
  end

  def record_change(action)
    MemoryChange.record!(self, action)
  end

  def under_cap
    return unless UserMemory.for(user, team).count >= MAX_PER_USER

    errors.add(:base, :cap_reached, count: MAX_PER_USER)
  end

  # The memory is already saved; a failed routine setup must not report it lost.
  def ensure_review
    MemoryReview.ensure_for(user, team)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
  end

  # A due date is something to prepare for, so Foresight must exist. A paused
  # one stays paused; a deleted one comes back, as Memory review does.
  def ensure_foresight
    Foresight.ensure_for(user, team)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
  end
end
