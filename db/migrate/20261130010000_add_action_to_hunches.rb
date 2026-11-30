class AddActionToHunches < ActiveRecord::Migration[8.1]
  def change
    add_column :hunches, :action, :text
  end
end
