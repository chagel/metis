class AddPromotionToAutonomies < ActiveRecord::Migration[8.1]
  def change
    add_column :autonomies, :cap, :integer
    add_column :autonomies, :snoozed_until, :datetime
    add_column :decisions, :moved_to, :integer
  end
end
