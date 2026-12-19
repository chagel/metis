class IndexAssistantMessagesOnCreatedAt < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :messages, :created_at, where: "role = 1", name: "index_messages_assistant_on_created_at", algorithm: :concurrently
  end
end
