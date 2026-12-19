# Deployment-wide limits on unattended (routine) work, and who is near them.
# Superuser-only: the limits cap spend on the deployment's provider keys.
class Settings::LimitsController < ApplicationController
  layout "settings"

  before_action :require_superuser!
  before_action :set_setting

  def show
    load_budgets
  end

  def update
    if @setting.update(limit_params)
      redirect_to limits_path, notice: t("flash.settings.limits.update.notice")
    else
      load_budgets
      render :show, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    @setting = DeploymentSetting.current
    retry
  end

  private

  def set_setting
    @setting = DeploymentSetting.current
  end

  def load_budgets
    @budgets = UnattendedBudget.active.sort_by { |budget| [ -budget.runs, -budget.cost ] }
  end

  def limit_params
    params.expect(deployment_setting: %i[unattended_daily_runs unattended_daily_cost])
  end
end
