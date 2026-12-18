# Daily limits on one user's unattended work (routine fires), over a rolling
# 24 hours. A fire past either limit is refused before its conversation
# exists. Limits come from DeploymentSetting. See docs/unattended-runs.md.
class UnattendedBudget
  class Exceeded < StandardError
    attr_reader :kind

    def initialize(message, kind:)
      super(message)
      @kind = kind
    end
  end

  WINDOW = 24.hours
  WARN_AT = 0.8

  # Users with a routine run or a refused fire in the window.
  def self.active_users
    since = WINDOW.ago
    User.where(id: Conversation.routines.where(created_at: since..).select(:user_id))
      .or(User.where(id: BudgetRefusal.since(since).select(:user_id)))
  end

  def initialize(user, setting: DeploymentSetting.current)
    @user = user
    @setting = setting
  end

  attr_reader :user

  def check!
    raise Exceeded.new(I18n.t("unattended_budget.runs", limit: run_limit), kind: :runs) if runs >= run_limit
    raise Exceeded.new(I18n.t("unattended_budget.cost", limit: format("%.2f", cost_limit)), kind: :cost) if cost >= cost_limit
  end

  def runs = @runs ||= recent.count

  def cost = @cost ||= Message.assistant.where(conversation: recent).sum(:cost).to_f

  def refusals = @refusals ||= BudgetRefusal.where(user: @user).since(WINDOW.ago).count

  def run_limit = @setting.unattended_runs_limit

  def cost_limit = @setting.unattended_cost_limit

  # :over once a limit is reached or a fire was refused, :warn from WARN_AT.
  def level
    return :over if refusals.positive? || runs >= run_limit || cost >= cost_limit
    return :warn if runs >= run_limit * WARN_AT || cost >= cost_limit * WARN_AT

    :ok
  end

  private

  def recent = @user.conversations.routines.where(created_at: WINDOW.ago..)
end
