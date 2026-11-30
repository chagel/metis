class CreateAutonomies < ActiveRecord::Migration[8.1]
  def change
    create_table :autonomies do |t|
      t.references :team, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.integer :level, null: false
      t.integer :streak, null: false, default: 0
      t.datetime :changed_at
      t.timestamps
    end
    add_index :autonomies, %i[team_id user_id kind], unique: true
    add_column :decisions, :params, :text
  end
end
