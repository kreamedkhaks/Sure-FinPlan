class AddGrowthRatesToRetirementPlans < ActiveRecord::Migration[8.1]
  # Yearly growth by type of account, as decimal strings. Empty, as for every
  # plan so far, leaves each account on the plan's one rate.
  def change
    add_column :retirement_plans, :growth_rates, :jsonb, default: {}, null: false
  end
end
