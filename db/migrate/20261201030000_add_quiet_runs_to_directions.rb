class AddQuietRunsToDirections < ActiveRecord::Migration[8.1]
  def change
    add_column :directions, :quiet_runs, :integer, null: false, default: 0
  end
end
