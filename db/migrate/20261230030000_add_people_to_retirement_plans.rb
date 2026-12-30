class AddPeopleToRetirementPlans < ActiveRecord::Migration[8.1]
  # Who else a plan is for. A partner's income is on the plan's own lines; the
  # children are names and years of birth, for the milestones they give a plan.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.string :partner_name
      t.integer :partner_birth_year
      t.jsonb :children, null: false, default: []
    end

    add_check_constraint :retirement_plans, "partner_birth_year IS NULL OR (partner_birth_year >= 1900 AND partner_birth_year <= 2100)",
                         name: "chk_retirement_plans_partner_birth_year"
  end
end
