class AddQuietCountedInToDirections < ActiveRecord::Migration[8.1]
  def change
    add_column :directions, :quiet_counted_in, :bigint
  end
end
