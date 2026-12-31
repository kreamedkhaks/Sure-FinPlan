class AddFlexiblePercentToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  def change
    add_column :retirement_plan_streams, :flexible_percent, :integer
    add_check_constraint :retirement_plan_streams, "flexible_percent BETWEEN 0 AND 100", name: "chk_retirement_plan_streams_flexible_percent"
  end
end
