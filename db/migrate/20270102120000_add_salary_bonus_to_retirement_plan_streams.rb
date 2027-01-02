class AddSalaryBonusToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  def change
    add_column :retirement_plan_streams, :bonus, :decimal, precision: 14, scale: 2, default: 0, null: false
    add_column :retirement_plan_streams, :bonus_kind, :string, default: "percent", null: false
    add_column :retirement_plan_streams, :include_bonus, :boolean, default: true, null: false
    add_check_constraint :retirement_plan_streams,
      "bonus >= 0 AND ((bonus_kind = 'percent' AND bonus <= 1000) OR (bonus_kind = 'amount' AND bonus <= 100000000))",
      name: "chk_retirement_plan_streams_bonus"
  end
end
