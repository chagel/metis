class CreateBudgetRefusals < ActiveRecord::Migration[8.1]
  def change
    create_table :budget_refusals do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.datetime :created_at, null: false
    end
    add_index :budget_refusals, [ :user_id, :created_at ]
  end
end
