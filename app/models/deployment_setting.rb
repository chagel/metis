# Deployment-wide settings a superuser changes at runtime. One row; a blank
# column falls back to the env-configured default.
class DeploymentSetting < ApplicationRecord
  SINGLETON_ID = 1
  # The columns' capacity: int4 and decimal(10,2).
  MAX_RUNS = 2_147_483_647
  MAX_COST = 99_999_999.99

  validates :unattended_daily_runs, numericality: { only_integer: true, in: 0..MAX_RUNS }, allow_nil: true
  validates :unattended_daily_cost, numericality: { in: 0..MAX_COST }, allow_nil: true

  def self.current = find_or_initialize_by(id: SINGLETON_ID)

  def unattended_runs_limit = unattended_daily_runs || Rails.application.config.x.agent.unattended_daily_runs

  def unattended_cost_limit = unattended_daily_cost || Rails.application.config.x.agent.unattended_daily_cost.to_d
end
