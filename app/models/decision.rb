# What Metis proposed or did for a user, why, and how it turned out: the
# decision ladder's log. Owned by its team; the subject is only pointed at.
class Decision < ApplicationRecord
  RETENTION = 90.days

  enum :level, DecisionKind::LEVELS
  enum :status, { proposed: 0, done: 1 }
  enum :outcome, { accepted_unchanged: 0, accepted_edited: 1, rejected: 2, undone: 3, expired: 4 }, prefix: true

  belongs_to :team
  belongs_to :user
  belongs_to :conversation, optional: true

  encrypts :summary, :rationale

  validates :kind, inclusion: { in: DecisionKind::ALL.keys }
  validates :summary, :subject_gid, presence: true

  scope :for, ->(user, team) { where(user: user, team: team) }
  scope :newest_first, -> { order(decided_at: :desc, id: :desc) }
  scope :open, -> { where(outcome: nil) }
  scope :settled, -> { where.not(outcome: nil) }
  scope :about, ->(subject) { where(subject_gid: subject.to_global_id.to_s) }

  # Logging never breaks the action it records.
  def self.record!(kind, subject:, user:, team:, summary:, status: :done, rationale: nil, evidence: [], conversation: nil)
    info = DecisionKind.fetch(kind)
    now = Time.current
    create!(kind: kind, level: info.start, status: status, subject_gid: subject.to_global_id.to_s,
            user: user, team: team, conversation: conversation, summary: summary.to_s.truncate(300),
            rationale: rationale.presence, evidence: Array(evidence), decided_at: now,
            undo_until: (now + info.window if info.window && status.to_sym == :done))
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true)
    nil
  end

  # Summaries are stored, so they're written in the user's language, not the job's.
  def self.summary_for(user, &) = I18n.with_locale(user.language.presence || I18n.default_locale, &)

  def self.settle!(subject, outcome)
    open.about(subject).order(:decided_at).last&.update!(outcome: outcome, outcome_at: Time.current)
  end

  def self.settle_all!(subjects, outcome)
    open.where(subject_gid: subjects.map { it.to_global_id.to_s })
        .update_all(outcome: outcomes.fetch(outcome), outcome_at: Time.current, updated_at: Time.current)
  end

  # Run hourly (config/recurring.yml): an action no one reversed in its window is kept.
  def self.settle_due!
    open.where(undo_until: ..Time.current).find_each do |decision|
      outcome = decision.subject.try(:decision_outcome, decision.decided_at) || :accepted_unchanged
      decision.update!(outcome: outcome, outcome_at: Time.current)
    end
  end

  def self.prune! = settled.where(decided_at: ...RETENTION.ago).delete_all

  def self.outcome_counts(decisions) = decisions.settled.group(:outcome).count

  def subject = GlobalID::Locator.locate(subject_gid)
end
