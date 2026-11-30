# What Metis proposed or did for a user, why, and how it turned out: the
# decision ladder's log. Owned by its team; the subject is only pointed at.
class Decision < ApplicationRecord
  RETENTION = 90.days

  class CannotUndo < StandardError; end
  class CannotApply < StandardError; end

  enum :level, DecisionKind::LEVELS
  enum :status, { proposed: 0, done: 1 }
  enum :moved_to, DecisionKind::LEVELS, prefix: true
  enum :outcome, { accepted_unchanged: 0, accepted_edited: 1, rejected: 2, undone: 3, expired: 4 }, prefix: true

  belongs_to :team
  belongs_to :user
  belongs_to :conversation, optional: true

  serialize :params, coder: JSON
  encrypts :summary, :rationale, :params

  validates :kind, inclusion: { in: DecisionKind::ALL.keys }
  validates :summary, :subject_gid, presence: true

  scope :for, ->(user, team) { where(user: user, team: team) }
  scope :newest_first, -> { order(decided_at: :desc, id: :desc) }
  scope :open, -> { where(outcome: nil) }
  scope :settled, -> { where.not(outcome: nil) }
  scope :about, ->(subject) { where(subject_gid: subject.to_global_id.to_s) }
  scope :undoable, -> { done.open.where(undo_until: Time.current..) }
  scope :suggested, -> { proposed.open.where.not(params: nil).where(undo_until: Time.current..) }

  after_update_commit -> { Autonomy.tally!(self) }, if: -> { saved_change_to_outcome? && outcome && !outcome_expired? }

  # Logging never breaks the action it records: record and settle report and go on.
  # A kind's window is how long an action can be undone, or a suggestion applied.
  def self.record!(kind, subject:, user:, team:, summary:, status: :done, rationale: nil, evidence: [], conversation: nil,
                   params: nil, at: Time.current)
    window = DecisionKind.fetch(kind).window
    create!(kind: kind, level: Autonomy.level_for(user, team, kind), status: status, subject_gid: subject.to_global_id.to_s,
            user: user, team: team, conversation: conversation, summary: summary.to_s.truncate(300),
            rationale: rationale.presence, evidence: Array(evidence), params: params, decided_at: at,
            undo_until: (at + window if window))
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
    nil
  end

  # Summaries are stored, so they're written in the user's language, not the job's.
  def self.summary_for(user, &) = I18n.with_locale(user.language.presence || I18n.default_locale, &)

  # kind: when one subject has decisions of several kinds (a hunch, and Metis setting it aside).
  def self.settle!(subject, outcome, kind: nil)
    scope = open.about(subject)
    scope = scope.where(kind: kind) if kind
    scope.order(:decided_at).last&.update!(outcome: outcome, outcome_at: Time.current)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
    nil
  end

  # Settles open decisions about these subjects; in_window: only actions whose window is still open.
  def self.settle_all!(subjects, outcome, in_window: false)
    scope = open.where(subject_gid: subjects.map { it.to_global_id.to_s })
    scope = scope.where(undo_until: Time.current..) if in_window
    scope.find_each { it.update!(outcome: outcome, outcome_at: Time.current) }
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
    nil
  end

  # Run hourly (config/recurring.yml). An edit or undo settles as it happens (UserMemory), so an
  # action still open when its window has passed was kept; a suggestion left that long expired.
  def self.settle_due!
    open.where(undo_until: ..Time.current).find_each do
      it.update!(outcome: it.done? ? :accepted_unchanged : :expired, outcome_at: Time.current)
    end
  end

  def self.prune! = settled.where(decided_at: ...RETENTION.ago).delete_all

  def self.outcome_counts(decisions) = decisions.settled.group(:outcome).count

  def subject
    GlobalID::Locator.locate(subject_gid)
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def undoable? = done? && outcome.nil? && undo_until&.future?

  # Marks the action undone and has its subject reverse it, together or not at all.
  def undo!
    transaction do
      lock!
      raise CannotUndo, I18n.t("decisions.undo.closed") unless undoable?

      target = subject or raise CannotUndo, I18n.t("decisions.undo.gone")
      # Settled first, so the subject's own settle-on-change hooks see nothing open to mark edited.
      update!(outcome: :undone, outcome_at: Time.current)
      target.undo!
    end
  rescue ActiveRecord::RecordInvalid => e
    raise CannotUndo, e.record.errors.full_messages.to_sentence
  end

  def suggestion_open? = proposed? && outcome.nil? && params.present? && undo_until&.future?

  def apply! = answer!(:accepted_unchanged) { DecisionKind.fetch(kind).handler.constantize.apply_suggestion!(self) }
  def dismiss! = answer!(:rejected)

  private

  def answer!(outcome)
    transaction do
      lock!
      raise CannotApply, I18n.t("decisions.apply.closed") unless suggestion_open?

      update!(outcome: outcome, outcome_at: Time.current)
      yield if block_given?
    end
  rescue ActiveRecord::RecordInvalid => e
    raise CannotApply, e.record.errors.full_messages.to_sentence
  end
end
