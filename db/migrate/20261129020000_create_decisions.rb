class CreateDecisions < ActiveRecord::Migration[8.1]
  def change
    create_table :decisions do |t|
      t.references :team, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :conversation, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.integer :level, null: false
      t.integer :status, null: false
      t.integer :outcome
      t.text :summary, null: false
      t.text :rationale
      t.jsonb :evidence, null: false, default: []
      t.string :subject_gid, null: false
      t.datetime :decided_at, null: false
      t.datetime :undo_until
      t.datetime :outcome_at
      t.timestamps
    end
    add_index :decisions, %i[team_id user_id decided_at]
    add_index :decisions, :subject_gid
    add_index :decisions, :undo_until, where: "outcome IS NULL"
  end
end
