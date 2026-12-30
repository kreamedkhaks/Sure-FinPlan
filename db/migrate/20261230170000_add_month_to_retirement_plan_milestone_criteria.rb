class AddMonthToRetirementPlanMilestoneCriteria < ActiveRecord::Migration[8.1]
  # With the year, from 1 for January. Null is January.
  def change
    add_column :retirement_plan_milestone_criteria, :month, :integer
    add_check_constraint :retirement_plan_milestone_criteria, "month IS NULL OR month BETWEEN 1 AND 12", name: "chk_retirement_plan_milestone_criteria_month"
  end
end
