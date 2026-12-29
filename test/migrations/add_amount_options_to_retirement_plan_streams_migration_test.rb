# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261229210000_add_amount_options_to_retirement_plan_streams")

# Saved streams keep meaning what they did, and `down` refuses to lose one-off
# income. The schema changes roll back with the test's transaction.
class AddAmountOptionsToRetirementPlanStreamsMigrationTest < ActiveSupport::TestCase
  setup do
    RetirementPlan.delete_all
    @plan = RetirementPlan.create!(user: users(:family_admin))
    @stream = @plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000)
  end

  teardown { RetirementPlan::Stream.reset_column_information }

  test "down then up restores the schema, and a saved stream is yearly, at inflation, without a repeat" do
    before = shape

    migrate(:down)
    assert_empty shape[:columns] & %w[amount_period every_years growth_rate]
    migrate(:up)

    assert_equal before, shape
    assert_equal [ [ @stream.id, 12_000, "year", 0, nil ] ],
      connection.select_rows("SELECT id, annual_amount, amount_period, growth_rate, every_years FROM retirement_plan_streams")
  end

  test "down refuses while there is one-off income" do
    @plan.streams.create!(kind: "one_off_income", name: "Inheritance", annual_amount: 1, start_year: 2040)

    assert_raises(ActiveRecord::IrreversibleMigration) { migrate(:down) }
  end

  private
    def connection = ActiveRecord::Base.connection

    def migrate(direction)
      ActiveRecord::Migration.suppress_messages { AddAmountOptionsToRetirementPlanStreams.new.migrate(direction) }
    end

    def shape
      { columns: connection.columns("retirement_plan_streams").map(&:name).sort,
        constraints: connection.check_constraints("retirement_plan_streams").map(&:name).sort }
    end
end
