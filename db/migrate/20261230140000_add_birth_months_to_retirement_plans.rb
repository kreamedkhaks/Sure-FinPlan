class AddBirthMonthsToRetirementPlans < ActiveRecord::Migration[8.1]
  # From 1 for January, which is also what null counts as.
  def change
    add_column :retirement_plans, :birth_month, :integer
    add_column :retirement_plans, :partner_birth_month, :integer
    add_check_constraint :retirement_plans, "birth_month IS NULL OR birth_month BETWEEN 1 AND 12", name: "chk_retirement_plans_birth_month"
    add_check_constraint :retirement_plans, "partner_birth_month IS NULL OR partner_birth_month BETWEEN 1 AND 12", name: "chk_retirement_plans_partner_birth_month"
  end
end
