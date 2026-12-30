class AddBracketTaxesToRetirementPlans < ActiveRecord::Migration[8.1]
  # Where a plan's household pays tax, for one that works tax out from brackets.
  # Plans made before keep the rate on each of their incomes. `own_tax_rate`
  # marks an income that keeps its rate in a plan that uses brackets.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.boolean :tax_by_bracket, null: false, default: false
      t.boolean :tax_joint, null: false, default: false
      t.string :tax_state
      t.string :tax_place
      t.decimal :tax_local_rate, precision: 6, scale: 5
    end
    add_check_constraint :retirement_plans, "tax_local_rate IS NULL OR (tax_local_rate >= 0 AND tax_local_rate < 1)", name: "chk_retirement_plans_tax_local_rate"

    add_column :retirement_plan_streams, :own_tax_rate, :boolean, null: false, default: false
  end
end
