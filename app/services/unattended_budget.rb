# Daily limits on one user's unattended work (routine fires), over a rolling
# 24 hours. A fire past either limit is refused before its conversation
# exists. Limits come from DeploymentSetting. See docs/unattended-runs.md.
class UnattendedBudget
  class Exceeded < StandardError; end

  WINDOW = 24.hours
  WARN_AT = BigDecimal("0.8")

  # One budget per user with a routine run or a refused fire in the window,
  # from three grouped queries.
  def self.active(setting: DeploymentSetting.current)
    since = WINDOW.ago
    recent = Conversation.routine_fired.where(created_at: since..)
    runs = recent.group(:user_id).count
    cost = Message.routine_replies.joins(:conversation).merge(recent).group("conversations.user_id").sum(:cost)
    refusals = BudgetRefusal.since(since).group(:user_id).count
    current = BudgetRefusal.since(refusal_cutoff(setting)).group(:user_id).count
    User.where(id: runs.keys | refusals.keys).map do |user|
      new(user, setting: setting, runs: runs[user.id].to_i, cost: cost[user.id].to_d,
        refusals: refusals[user.id].to_i, current_refusals: current[user.id].to_i)
    end
  end

  # A refusal under limits since raised no longer marks the user over.
  def self.refusal_cutoff(setting) = [ WINDOW.ago, setting.updated_at ].compact.max

  attr_reader :user

  def initialize(user, setting: DeploymentSetting.current, runs: nil, cost: nil, refusals: nil, current_refusals: nil)
    @user = user
    @setting = setting
    @runs, @cost, @refusals, @current_refusals = runs, cost, refusals, current_refusals
  end

  def check!
    raise Exceeded, I18n.t("unattended_budget.runs", limit: run_limit) if runs_reached?
    raise Exceeded, I18n.t("unattended_budget.cost", limit: format("%.2f", cost_limit)) if cost_reached?
  end

  def runs = @runs ||= recent.count

  def cost = @cost ||= Message.routine_replies.where(conversation: recent).sum(:cost)

  def refusals = @refusals ||= @user.budget_refusals.since(WINDOW.ago).count

  def current_refusals = @current_refusals ||= @user.budget_refusals.since(self.class.refusal_cutoff(@setting)).count

  def run_limit = @setting.unattended_runs_limit

  def cost_limit = @setting.unattended_cost_limit

  def level
    return :over if current_refusals.positive? || reached?

    near? ? :warn : :ok
  end

  def reached? = runs_reached? || cost_reached?

  def near? = !reached? && (runs >= run_limit * WARN_AT || cost >= cost_limit * WARN_AT)

  def disabled? = run_limit.zero? || cost_limit.zero?

  private

  def runs_reached? = runs >= run_limit

  def cost_reached? = cost >= cost_limit

  def recent = @user.conversations.routine_fired.where(created_at: WINDOW.ago..)
end
