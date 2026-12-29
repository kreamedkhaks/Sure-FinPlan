# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261230010000_add_income_to_retirement_plans")

# Existing plans keep reading the income in transactions, and existing lines
# their amounts. The changes roll back with the test.
class AddIncomeToRetirementPlansMigrationTest < ActiveSupport::TestCase
  STREAM_COLUMNS = %w[income_type earner tax_rate part_time_share part_time_from part_time_to].freeze

  setup do
    user = users(:family_member)
    RetirementPlan.where(user: user).delete_all
    @plan = RetirementPlan.create!(user: user)
    @stream = @plan.streams.create!(kind: "income", name: "Pension", amount: "1000", amount_period: "week")
  end

  test "up leaves plans on tracked income and lines untaxed" do
    migrate(:down)
    assert_empty STREAM_COLUMNS & columns("retirement_plan_streams")
    assert_not_includes columns("retirement_plans"), "own_income"
    # A period the older code does not know becomes the yearly amount it holds.
    assert_equal [ "year", 52_000 ], row("SELECT amount_period, annual_amount FROM retirement_plan_streams WHERE id = '#{@stream.id}'")

    migrate(:up)
    assert_equal [ 0, nil, 52_000 ], row("SELECT tax_rate, part_time_share, annual_amount FROM retirement_plan_streams WHERE id = '#{@stream.id}'")
    assert_equal [ false ], row("SELECT own_income FROM retirement_plans WHERE id = '#{@plan.id}'")
  end

  test "up lets an amount be paid every two weeks, and no other period in" do
    migrate(:down)
    migrate(:up)

    connection.execute("UPDATE retirement_plan_streams SET amount_period = 'two_weeks'")
    assert_raises(ActiveRecord::StatementInvalid) { connection.execute("UPDATE retirement_plan_streams SET amount_period = 'day'") }
  end

  private
    def connection
      ActiveRecord::Base.connection
    end

    def migrate(direction)
      ActiveRecord::Migration.suppress_messages { AddIncomeToRetirementPlans.new.migrate(direction) }
      connection.schema_cache.clear!
    end

    def columns(table)
      connection.columns(table).map(&:name)
    end

    def row(sql)
      connection.select_rows(sql).sole
    end
end
