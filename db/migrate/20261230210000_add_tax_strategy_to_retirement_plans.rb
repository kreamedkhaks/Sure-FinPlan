class AddTaxStrategyToRetirementPlans < ActiveRecord::Migration[8.1]
  # A federal bracket to stay within, as its rate in percent, and what is done
  # up to it. Ages are the user's, and the cap is in today's money.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.integer :strategy_bracket
      t.boolean :strategy_converts, default: false, null: false
      t.boolean :strategy_shields, default: false, null: false
      t.integer :conversions_from_age
      t.integer :conversions_until_age
      t.decimal :conversions_yearly_cap, precision: 19, scale: 4
      t.check_constraint "conversions_from_age IS NULL OR conversions_until_age IS NULL OR conversions_from_age <= conversions_until_age", name: "chk_retirement_plans_conversion_ages"
      t.check_constraint "conversions_yearly_cap IS NULL OR conversions_yearly_cap > 0", name: "chk_retirement_plans_conversions_yearly_cap"
    end
  end
end
