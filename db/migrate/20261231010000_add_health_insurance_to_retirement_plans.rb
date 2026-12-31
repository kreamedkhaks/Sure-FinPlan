class AddHealthInsuranceToRetirementPlans < ActiveRecord::Migration[8.1]
  # The people a household's insurance subsidy goes by, blank for those the plan
  # knows of. And the limits a tax strategy keeps income to: the subsidy's in
  # percent of the poverty level, and the number of Medicare surcharges accepted.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.integer :insurance_household_size
      t.integer :strategy_subsidy_limit
      t.integer :strategy_surcharge_tier
      t.check_constraint "insurance_household_size IS NULL OR insurance_household_size > 0", name: "chk_retirement_plans_insurance_household_size"
    end
  end
end
