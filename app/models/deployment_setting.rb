# Deployment-wide settings a superuser changes at runtime. One row; a blank
# column falls back to the env-configured default.
class DeploymentSetting < ApplicationRecord
  validates :unattended_daily_runs, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :unattended_daily_cost, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  def self.current = first_or_initialize

  def unattended_runs_limit = unattended_daily_runs || Rails.application.config.x.agent.unattended_daily_runs

  def unattended_cost_limit = unattended_daily_cost&.to_f || Rails.application.config.x.agent.unattended_daily_cost
end
