class AddGainsLimitAndSwitchToTaxStrategies < ActiveRecord::Migration[8.1]
  # A strategy can keep investment gains in the 0% bracket, and be switched off
  # without losing what it is set to.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.boolean :strategy_gains_limit, default: false, null: false
      t.boolean :strategy_on, default: true, null: false
    end
  end
end
