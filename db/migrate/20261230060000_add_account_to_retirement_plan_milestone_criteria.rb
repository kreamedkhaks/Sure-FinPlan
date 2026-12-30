class AddAccountToRetirementPlanMilestoneCriteria < ActiveRecord::Migration[8.1]
  # The account whose balance a condition follows. One whose account is deleted
  # stays, and is not met until its user picks another.
  def change
    add_reference :retirement_plan_milestone_criteria, :account, type: :uuid, foreign_key: { on_delete: :nullify }
  end
end
