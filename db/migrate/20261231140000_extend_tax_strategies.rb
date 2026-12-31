class ExtendTaxStrategies < ActiveRecord::Migration[8.1]
  def up
    change_table :retirement_plans, bulk: true do |t|
      t.string :strategy_target, null: false, default: "bracket"
      t.decimal :strategy_income_target, precision: 19, scale: 4
      t.boolean :strategy_avoids_niit, null: false, default: false
      t.boolean :strategy_harvests, null: false, default: false
      t.integer :strategy_from_age
      t.integer :strategy_until_age
      t.integer :shields_from_age
      t.integer :shields_until_age
      t.integer :harvests_from_age
      t.integer :harvests_until_age
      t.decimal :harvests_yearly_cap, precision: 19, scale: 4
      # A limit on gains is now the bracket they stay in, no longer only the 0% one.
      t.change_default :strategy_gains_limit, from: false, to: nil
      t.change_null :strategy_gains_limit, true
      t.change :strategy_gains_limit, :integer, using: "CASE WHEN strategy_gains_limit THEN 0 END"
    end

    add_check_constraint :retirement_plans, "strategy_target IN ('bracket', 'surcharge', 'subsidy', 'income')", name: "chk_retirement_plans_strategy_target"
    add_check_constraint :retirement_plans, "strategy_income_target IS NULL OR strategy_income_target > 0", name: "chk_retirement_plans_strategy_income_target"
    add_check_constraint :retirement_plans, "harvests_yearly_cap IS NULL OR harvests_yearly_cap > 0", name: "chk_retirement_plans_harvests_yearly_cap"
    %w[strategy shields harvests].each do |prefix|
      add_check_constraint :retirement_plans, "#{prefix}_from_age IS NULL OR #{prefix}_until_age IS NULL OR #{prefix}_from_age <= #{prefix}_until_age", name: "chk_retirement_plans_#{prefix}_ages"
    end
  end

  def down
    %w[strategy_ages shields_ages harvests_ages harvests_yearly_cap strategy_income_target strategy_target].each do |name|
      remove_check_constraint :retirement_plans, name: "chk_retirement_plans_#{name}"
    end

    change_table :retirement_plans, bulk: true do |t|
      t.change :strategy_gains_limit, :boolean, using: "strategy_gains_limit = 0 AND strategy_gains_limit IS NOT NULL"
      t.change_null :strategy_gains_limit, false
      t.change_default :strategy_gains_limit, from: nil, to: false
      t.remove :strategy_target, :strategy_income_target, :strategy_avoids_niit, :strategy_harvests, :strategy_from_age, :strategy_until_age,
               :shields_from_age, :shields_until_age, :harvests_from_age, :harvests_until_age, :harvests_yearly_cap
    end
  end
end
