class TrackQuietFiresOnDirections < ActiveRecord::Migration[8.1]
  def change
    add_column :directions, :quiet_fires, :jsonb, null: false, default: []
    rename_column :directions, :quiet_counted_in, :found_in
    remove_column :directions, :quiet_runs, :integer, null: false, default: 0
  end
end
