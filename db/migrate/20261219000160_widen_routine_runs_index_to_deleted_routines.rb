class WidenRoutineRunsIndexToDeletedRoutines < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  NAME = "index_conversations_routine_runs_on_user_and_created_at"

  def up = replace_index("routine_id IS NOT NULL OR settings->>'fired_by_routine' = 'true'")

  def down = replace_index("routine_id IS NOT NULL")

  private

  def replace_index(condition)
    remove_index :conversations, name: NAME, algorithm: :concurrently, if_exists: true
    add_index :conversations, %i[user_id created_at], where: condition, name: NAME, algorithm: :concurrently
  end
end
