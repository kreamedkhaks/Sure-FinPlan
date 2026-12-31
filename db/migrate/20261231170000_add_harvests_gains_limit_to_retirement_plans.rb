class AddHarvestsGainsLimitToRetirementPlans < ActiveRecord::Migration[8.1]
  def change
    add_column :retirement_plans, :harvests_gains_limit, :integer
  end
end
