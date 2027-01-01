class AddAssumptionsToRetirementPlanPurchases < ActiveRecord::Migration[8.1]
  def change
    add_column :retirement_plan_purchases, :assumptions, :jsonb, default: {}, null: false
    add_check_constraint :retirement_plan_purchases, "jsonb_typeof(assumptions) = 'object'", name: "chk_plan_purchase_assumptions"
  end
end
