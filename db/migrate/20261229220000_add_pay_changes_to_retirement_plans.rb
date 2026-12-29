class AddPayChangesToRetirementPlans < ActiveRecord::Migration[8.1]
  # How the plan's pay moves before retirement: a yearly raise against
  # inflation, and a stretch of years on part of it. The defaults leave every
  # saved plan's pay as it was.
  def change
    change_table :retirement_plans, bulk: true do |t|
      t.decimal :pay_growth_rate, precision: 6, scale: 4, null: false, default: 0
      t.decimal :part_time_share, precision: 5, scale: 4
      t.integer :part_time_from
      t.integer :part_time_to
    end

    add_check_constraint :retirement_plans, "pay_growth_rate >= -0.2 AND pay_growth_rate <= 0.2", name: "chk_retirement_plans_pay_growth_rate"
    add_check_constraint :retirement_plans, "part_time_share >= 0 AND part_time_share < 1", name: "chk_retirement_plans_part_time_share"
    add_check_constraint :retirement_plans, "num_nonnulls(part_time_share, part_time_from, part_time_to) IN (0, 3) AND (part_time_from IS NULL OR part_time_from <= part_time_to)",
                         name: "chk_retirement_plans_part_time_years"
  end
end
