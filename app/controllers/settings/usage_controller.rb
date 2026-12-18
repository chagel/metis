# Spend and tokens by day, user, team, model and source. A superuser sees the
# whole deployment or one team; a team admin sees their own team.
class Settings::UsageController < ApplicationController
  layout "settings"

  before_action :require_usage_access!

  def show
    @teams = Team.order(:name) if current_user.superuser?
    @report = UsageReport.new(period: params[:period], team: report_team)
    @users = User.where(id: @report.by_user.map(&:key)).index_by(&:id)
    @team_names = Team.where(id: @report.by_team.map(&:key)).pluck(:id, :name).to_h
  end

  private

  def require_usage_access!
    return if current_user.superuser? || team_manager?

    redirect_to profile_path, alert: t("flash.authorization.not_team_admin")
  end

  def report_team
    return current_team unless current_user.superuser?

    Team.find(params[:team_id]) if params[:team_id].present?
  end
end
