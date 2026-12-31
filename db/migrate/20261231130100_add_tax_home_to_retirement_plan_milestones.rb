class AddTaxHomeToRetirementPlanMilestones < ActiveRecord::Migration[8.1]
  # Where a move takes the household to, as the plan keeps where they live now.
  def change
    change_table :retirement_plan_milestones, bulk: true do |t|
      t.string :tax_state
      t.string :tax_place
      t.decimal :tax_local_rate, precision: 6, scale: 5
      t.check_constraint "tax_local_rate IS NULL OR tax_local_rate >= 0 AND tax_local_rate < 1", name: "chk_retirement_plan_milestones_tax_local_rate"
    end
  end
end
