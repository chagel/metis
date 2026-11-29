class AddDueOnToUserMemories < ActiveRecord::Migration[8.1]
  def change
    add_column :user_memories, :due_on, :date
    add_column :user_memories, :prepared_for_due_on, :date
    add_index :user_memories, :due_on, where: "due_on IS NOT NULL"
  end
end
