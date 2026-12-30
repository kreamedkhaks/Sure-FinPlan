class AddHomeRateToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  # A home's cost kept as a yearly share of its value, not as an amount. Empty
  # for one kept as an amount, and for every other line.
  def change
    add_column :retirement_plan_streams, :home_rate, :decimal, precision: 8, scale: 6
    add_check_constraint :retirement_plan_streams, "home_rate IS NULL OR (home_rate > 0 AND home_rate <= 1)", name: "chk_retirement_plan_streams_home_rate"
  end
end
