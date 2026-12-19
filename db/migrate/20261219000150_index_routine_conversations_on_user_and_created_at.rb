class IndexRoutineConversationsOnUserAndCreatedAt < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :conversations, %i[user_id created_at], where: "routine_id IS NOT NULL",
      name: "index_conversations_routine_runs_on_user_and_created_at", algorithm: :concurrently
  end
end
