# Deployment-wide limits on unattended (routine) work, and who is near them.
# Superuser-only: the limits cap spend on the deployment's provider keys.
class Settings::LimitsController < ApplicationController
  layout "settings"

  before_action :require_superuser!

  def show
    @setting = DeploymentSetting.current
    @budgets = UnattendedBudget.active_users.map { |user| UnattendedBudget.new(user, setting: @setting) }
      .sort_by { |budget| [ -budget.runs, -budget.cost ] }
  end

  def update
    @setting = DeploymentSetting.current
    if @setting.update(limit_params)
      redirect_to limits_path, notice: t("flash.settings.limits.update.notice")
    else
      @budgets = []
      render :show, status: :unprocessable_entity
    end
  end

  private

  def limit_params
    params.expect(deployment_setting: %i[unattended_daily_runs unattended_daily_cost])
  end
end
