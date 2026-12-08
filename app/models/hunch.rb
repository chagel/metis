# A guess at what a user will need, with the work already done: a draft,
# a research summary, a review. Recorded by the foresight run, then used,
# or dismissed on the Hunches page; those outcomes are the measure.
class Hunch < ApplicationRecord
  MAX_PER_RUN = 3
  TTL = 14.days
  OUTCOMES = { "used" => :accepted_unchanged, "dismissed" => :rejected }.freeze
  ACTION_KINDS = %w[workflow.start].freeze

  class CannotAct < StandardError; end

  enum :impact,     { low: 0, medium: 1, high: 2 }, prefix: true
  enum :confidence, { low: 0, medium: 1, high: 2 }, prefix: true
  enum :status,     { ready: 0, used: 1, dismissed: 2, expired: 3, set_aside: 4 }

  belongs_to :team
  belongs_to :user
  belongs_to :direction, optional: true
  belongs_to :source_memory, class_name: "UserMemory", optional: true
  belongs_to :conversation, optional: true

  serialize :action, coder: JSON
  encrypts :body, :why_now, :dismiss_reason, :action

  validates :title, presence: true, length: { maximum: 160 }
  validates :body, presence: true

  after_create_commit :show_live, :log_decision
  after_update_commit :settle_decision, if: :saved_change_to_status?
  after_commit -> { Hunch.broadcast_badge(user, team) }, if: -> { saved_change_to_id? || saved_change_to_status? }

  scope :for, ->(user, team) { where(user: user, team: team) }
  scope :newest_first, -> { order(created_at: :desc) }
  scope :best_first, -> { order(impact: :desc, created_at: :desc) }

  # Run hourly (config/recurring.yml).
  def self.expire_stale!
    now = Time.current
    ids = ready.where(created_at: ...TTL.ago).ids
    ready.where(id: ids).update_all(status: statuses[:expired], outcome_at: now, updated_at: now)
    rows = expired.where(id: ids, outcome_at: now).pluck(:id, :user_id, :team_id)
    Decision.settle_all!(rows.map { Hunch.new(id: it.first) }, :expired)
    rows.map { it.drop(1) }.uniq.each { |user_id, team_id| broadcast_badge(User.find(user_id), Team.find(team_id)) }
  end

  BADGE_ID = "hunches_nav_badge"

  def self.badge_locals(count) = { id: BADGE_ID, quiet: true, count: count }

  # The Hunches tab's ready count, live in the user's sidebar.
  def self.broadcast_badge(user, team)
    Turbo::StreamsChannel.broadcast_replace_to(
      [ user, team, :sidebar ], target: BADGE_ID,
      partial: "conversations/nav_badge", locals: badge_locals(self.for(user, team).ready.count)
    )
  end

  # The id of a live list of ready hunches: Ready, or one direction's.
  def self.list_target(direction = nil) = direction ? "direction_#{direction.id}_hunches" : "hunches_ready"

  # Decided outcomes of these hunches and the share used.
  def self.outcome_counts(hunches)
    counts = hunches.where(status: %i[used dismissed expired]).group(:status).count
    decided = counts.values.sum
    used = counts.fetch("used", 0)
    { used: used, dismissed: counts.fetch("dismissed", 0), expired: counts.fetch("expired", 0),
      used_rate: (used * 100 / decided if decided.positive?) }
  end

  # Plus what foresight cost per hunch used, over every foresight run (even
  # ones from a since-deleted routine). Each fire is its own conversation and
  # its first reply is the routine's turn; later replies are the user chatting.
  # Unknown (nil), never free, when a run is unpriced.
  def self.outcome_stats(user, team)
    counts = outcome_counts(self.for(user, team))
    runs = Conversation.where(user: user, team: team).purpose_runs(Foresight::PURPOSE)
    costs = Message.assistant.where(conversation: runs).order(:created_at, :id).pluck(:conversation_id, :cost)
                   .uniq(&:first).map(&:last)
    counts.merge(cost_per_used: (costs.sum / counts[:used] if counts[:used].positive? && costs.none?(&:nil?)))
  end

  def use!
    update!(status: :used, outcome_at: Time.current)
  end

  def proposal? = action.present?

  def proposed_workflow = @proposed_workflow ||= Workflow.enabled.find_by(team_id: team_id, id: action.to_h["workflow_id"])
  def proposed_project = @proposed_project ||= Project.find_by(team_id: team_id, id: action.to_h["project_id"])

  def do_it!
    workflow = proposed_workflow or raise CannotAct, I18n.t("hunches.do_it.workflow_gone")
    project = proposed_project or raise CannotAct, I18n.t("hunches.do_it.project_gone")
    transaction do
      lock!
      raise CannotAct, I18n.t("hunches.do_it.not_ready") unless ready?

      Decision.settle!(self, :accepted_unchanged, kind: log_kind)
      use!
      WorkflowRun.start(team: team, user: user, workflow: workflow, project: project, input: proposed_input,
                        title: title.truncate(Conversation::TITLE_MAX), trigger_summary: I18n.t("hunches.do_it.trigger"))
    end
  end

  def self.apply_suggestion!(decision)
    hunch = self.for(decision.user, decision.team).lock.find_by(id: decision.params["hunch_id"])
    raise Decision::CannotApply, I18n.t("decisions.apply.not_ready") unless hunch&.ready?

    hunch.set_aside!(decision.rationale)
  end

  # Metis taking an outdated hunch off the list: not an outcome, so the hunch measures leave it out.
  def set_aside!(reason)
    transaction do
      update!(status: :set_aside, dismiss_reason: reason, outcome_at: Time.current)
      Decision.settle!(self, :expired, kind: log_kind)
    end
  end

  # Reverses Metis setting it aside (Decision#undo!): ready again, its own decision reopened.
  def undo!
    raise Decision::CannotUndo, I18n.t("decisions.undo.not_set_aside") unless set_aside?

    update!(status: :ready, dismiss_reason: nil, outcome_at: nil)
    Decision.where(kind: log_kind).about(self).update_all(outcome: nil, outcome_at: nil, updated_at: Time.current)
  end

  def dismiss!(reason = nil)
    update!(status: :dismissed, dismiss_reason: reason.to_s.strip.presence, outcome_at: Time.current)
  end

  # The opening message of the chat a used hunch starts. With a message typed, the
  # hunch is only quoted: unmarked, it pulls replies to other questions back to itself.
  def prompt(message = nil)
    return work if message.blank?

    [ work.gsub(/^/, "> "), I18n.t("hunches.prompt.quoted"), message ].join("\n\n")
  end

  def log_kind = proposal? ? action["kind"] : "hunch.prepare"

  def log_decision(at: Time.current)
    Decision.record!(log_kind, status: proposal? ? :proposed : :done, subject: self, user: user, team: team, conversation: conversation,
                     summary: title, rationale: why_now, evidence: evidence, at: at)
  end

  def proposed_input = action.to_h["input"].presence

  private

  def work
    lines = [ "#{I18n.t("hunches.prompt.intro")} **#{title}**", "", body ]
    lines += [ "", "#{I18n.t("hunches.prompt.why_now")} #{why_now}" ] if why_now.present?
    sources = Array(evidence).filter_map { |e| e["url"].presence && "- [#{e["title"].presence || e["url"]}](#{e["url"]})" }
    lines += [ "", I18n.t("hunches.prompt.evidence"), *sources ] if sources.any?
    lines += proposal_lines if proposal? && proposed_workflow
    lines.join("\n")
  end

  def proposal_lines
    lines = [ "", I18n.t("hunches.prompt.proposes", workflow: proposed_workflow.name, project: proposed_project&.name) ]
    proposed_input ? lines + [ I18n.t("hunches.prompt.proposed_input"), "", proposed_input ] : lines
  end

  # A proposal continued in chat instead of done as proposed was reworked.
  def settle_decision
    outcome = used? && proposal? ? :accepted_edited : OUTCOMES[status]
    outcome && Decision.settle!(self, outcome, kind: log_kind)
  end

  def show_live
    [ nil, direction ].uniq.each { broadcast_prepend_to([ user, team, :hunches ], target: Hunch.list_target(it)) }
  end
end
