class AddAmountOptionsToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  KINDS = %w[expense income one_off].freeze

  # How an amount was entered, how it grows against inflation, and how often a
  # one-off comes round again; and one-off income beside one-off spending.
  # The defaults leave every saved stream as it was.
  def up
    change_table :retirement_plan_streams, bulk: true do |t|
      t.string :amount_period, null: false, default: "year"
      t.decimal :growth_rate, precision: 6, scale: 4, null: false, default: 0
      t.integer :every_years
    end

    add_check_constraint :retirement_plan_streams, "amount_period IN ('year', 'month')", name: "chk_retirement_plan_streams_amount_period"
    add_check_constraint :retirement_plan_streams, "growth_rate >= -0.2 AND growth_rate <= 0.2", name: "chk_retirement_plan_streams_growth_rate"
    add_check_constraint :retirement_plan_streams, "every_years IS NULL OR every_years > 0", name: "chk_retirement_plan_streams_every_years"
    allow_kinds KINDS + [ "one_off_income" ]
  end

  # One-off income has no older kind to go back to.
  def down
    if select_value("SELECT 1 FROM retirement_plan_streams WHERE kind = 'one_off_income' LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "delete the one-off income first"
    end

    allow_kinds KINDS
    remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_every_years"
    remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_growth_rate"
    remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_amount_period"

    change_table :retirement_plan_streams, bulk: true do |t|
      t.remove :amount_period, :growth_rate, :every_years
    end
  end

  private
    def allow_kinds(kinds)
      remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_kind"
      add_check_constraint :retirement_plan_streams, "kind IN (#{kinds.map { |kind| connection.quote(kind) }.join(", ")})", name: "chk_retirement_plan_streams_kind"
    end
end
