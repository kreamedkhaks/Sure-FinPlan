class AddSavingsTargetsToRetirementPlans < ActiveRecord::Migration[8.1]
  def change
    add_column :retirement_plans, :savings_targets, :jsonb, default: [], null: false
    add_check_constraint :retirement_plans, "jsonb_typeof(savings_targets) = 'array'", name: "chk_retirement_plans_savings_targets"
  end
end
