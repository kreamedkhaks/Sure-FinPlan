class AllowSeveralRetirementPlans < ActiveRecord::Migration[8.1]
  # A user keeps one main plan, any number of named ones beside it, and at most
  # one What If draft of each. Every plan saved so far becomes its user's main
  # one, through the column's default.
  def up
    change_table :retirement_plans, bulk: true do |t|
      t.string :name
      t.boolean :main, null: false, default: true
      t.uuid :what_if_of_id
    end

    remove_index :retirement_plans, name: "index_retirement_plans_on_user_id"
    add_index :retirement_plans, :user_id, unique: true, where: "main", name: "index_retirement_plans_on_user_id"
    add_index :retirement_plans, [ :user_id, :name ], unique: true
    add_index :retirement_plans, :what_if_of_id, unique: true

    add_foreign_key :retirement_plans, :retirement_plans, column: :what_if_of_id, on_delete: :cascade
    add_check_constraint :retirement_plans, "NOT (main AND what_if_of_id IS NOT NULL)", name: "chk_retirement_plans_what_if"
  end

  # Going back leaves room for one plan each, and which ones to lose is not a
  # migration's choice.
  def down
    if select_value("SELECT 1 FROM retirement_plans WHERE NOT main LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "delete every plan that is not a main one first"
    end

    remove_check_constraint :retirement_plans, name: "chk_retirement_plans_what_if"
    remove_foreign_key :retirement_plans, column: :what_if_of_id
    remove_index :retirement_plans, :what_if_of_id
    remove_index :retirement_plans, [ :user_id, :name ]
    remove_index :retirement_plans, name: "index_retirement_plans_on_user_id"
    add_index :retirement_plans, :user_id, unique: true, name: "index_retirement_plans_on_user_id"

    change_table :retirement_plans, bulk: true do |t|
      t.remove :name, :main, :what_if_of_id
    end
  end
end
