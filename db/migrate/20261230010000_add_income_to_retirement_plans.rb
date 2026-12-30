class AddIncomeToRetirementPlans < ActiveRecord::Migration[8.1]
  PERIODS = %w[year month].freeze
  MORE_PERIODS = %w[year quarter month twice_month two_weeks week].freeze

  # Income a plan holds itself, in place of what the family's transactions
  # show. Plans made before this keep reading those until income is entered.
  def change
    add_column :retirement_plans, :own_income, :boolean, null: false, default: false

    change_table :retirement_plan_streams, bulk: true do |t|
      t.string :income_type
      t.string :earner
      t.decimal :tax_rate, precision: 5, scale: 4, null: false, default: 0
      t.decimal :part_time_share, precision: 5, scale: 4
      t.integer :part_time_from
      t.integer :part_time_to
    end

    add_check_constraint :retirement_plan_streams, "tax_rate >= 0 AND tax_rate < 1", name: "chk_retirement_plan_streams_tax_rate"
    add_check_constraint :retirement_plan_streams, "part_time_share IS NULL OR (part_time_share >= 0 AND part_time_share < 1)",
                         name: "chk_retirement_plan_streams_part_time_share"

    reversible do |direction|
      direction.up { allow_periods(MORE_PERIODS) }
      direction.down do
        execute "UPDATE retirement_plan_streams SET amount_period = 'year' WHERE amount_period NOT IN ('year', 'month')"
        allow_periods(PERIODS)
      end
    end
  end

  private
    def allow_periods(periods)
      name = "chk_retirement_plan_streams_amount_period"
      remove_check_constraint :retirement_plan_streams, name: name
      add_check_constraint :retirement_plan_streams, "amount_period IN (#{periods.map { |period| "'#{period}'" }.join(", ")})", name: name
    end
end
