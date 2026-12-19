# Spend and tokens by day, user, team, model and source. A superuser sees the
# whole deployment or one team; a team admin sees their own team, without
# teammates' personal conversations. Superusers also get the unattended-run
# limits, saved through Settings::LimitsController.
class Settings::UsageController < ApplicationController
  layout "settings"

  before_action -> { redirect_to profile_path, alert: t("flash.authorization.not_team_admin") unless usage_viewer? }

  def show
    @teams = Team.order(:name) if current_user.superuser?
    @report = UsageReport.new(period: params[:period], team: report_team, viewer: (current_user unless current_user.superuser?))
    @users = User.where(id: @report.by_user.map(&:key)).index_by(&:id)
    @team_names = Team.where(id: @report.by_team.map(&:key)).pluck(:id, :name).to_h if @teams && @report.team.nil?
    load_limits if current_user.superuser?
  end

  private

  def load_limits
    @setting = DeploymentSetting.current
    @budgets = UnattendedBudget.active(setting: @setting).sort_by { |budget| [ -budget.runs, -budget.cost ] }
  end

  def report_team
    return current_team unless current_user.superuser?

    Team.find(params[:team_id]) if params[:team_id].present?
  end
end
