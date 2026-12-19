# Saves the deployment-wide limits on unattended (routine) work shown on
# Settings → Usage. Superuser-only: they cap spend on the deployment's provider keys.
class Settings::LimitsController < ApplicationController
  before_action :require_superuser!

  def update
    setting = DeploymentSetting.current
    if setting.update(limit_params)
      redirect_to usage_path, notice: t("flash.settings.limits.update.notice")
    else
      redirect_to usage_path, alert: setting.errors.full_messages.to_sentence
    end
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  private

  def limit_params
    params.expect(deployment_setting: %i[unattended_daily_runs unattended_daily_cost])
  end
end
