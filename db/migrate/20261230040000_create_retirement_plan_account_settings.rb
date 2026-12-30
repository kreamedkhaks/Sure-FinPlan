class CreateRetirementPlanAccountSettings < ActiveRecord::Migration[8.1]
  # How a plan treats one account. Apart from retirement_plan_accounts, whose
  # rows say which accounts fund a plan and are absent when all of them do.
  def change
    create_table :retirement_plan_account_settings, id: :uuid do |t|
      t.references :retirement_plan, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      # Null is the plan's own rate.
      t.decimal :growth_rate, precision: 6, scale: 4
      t.decimal :fee_rate, precision: 5, scale: 4, null: false, default: 0
      t.string :access, null: false, default: "open"
      t.integer :access_age
      t.decimal :penalty_rate, precision: 5, scale: 4, null: false, default: 0
      t.timestamps

      t.index [ :retirement_plan_id, :account_id ], unique: true, name: "idx_retirement_plan_account_settings_unique"
      t.check_constraint "growth_rate IS NULL OR (growth_rate > -1 AND growth_rate <= 1)", name: "chk_retirement_plan_account_settings_growth_rate"
      t.check_constraint "fee_rate >= 0 AND fee_rate <= 0.2", name: "chk_retirement_plan_account_settings_fee_rate"
      t.check_constraint "penalty_rate >= 0 AND penalty_rate < 1", name: "chk_retirement_plan_account_settings_penalty_rate"
      t.check_constraint "access IN ('open', 'penalty', 'locked', 'never')", name: "chk_retirement_plan_account_settings_access"
      t.check_constraint "access NOT IN ('penalty', 'locked') OR access_age IS NOT NULL", name: "chk_retirement_plan_account_settings_access_age"
    end

    # Where what a year saves goes. Null is the first cash account.
    add_reference :retirement_plans, :savings_account, type: :uuid, foreign_key: { to_table: :accounts, on_delete: :nullify }
  end
end
