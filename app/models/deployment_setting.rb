# Deployment-wide settings a superuser changes at runtime. One row; a blank
# column falls back to the env-configured default.
class DeploymentSetting < ApplicationRecord
  SINGLETON_ID = 1

  validates :unattended_daily_runs, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :unattended_daily_cost, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  def self.current = find_or_initialize_by(id: SINGLETON_ID)

  def unattended_runs_limit = unattended_daily_runs || Rails.application.config.x.agent.unattended_daily_runs

  def unattended_cost_limit = unattended_daily_cost || Rails.application.config.x.agent.unattended_daily_cost.to_d
end
