class CreateDeploymentSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :deployment_settings do |t|
      t.integer :unattended_daily_runs
      t.decimal :unattended_daily_cost, precision: 10, scale: 2
      t.timestamps
    end
  end
end
