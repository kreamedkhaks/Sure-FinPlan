# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261231180000_create_retirement_plan_contributions")

# What an income contributed keeps its size and what it did in a plan. The
# changes roll back with the test.
class CreateRetirementPlanContributionsMigrationTest < ActiveSupport::TestCase
  setup do
    user = users(:family_member)
    RetirementPlan.where(user: user).delete_all
    @stream = RetirementPlan.create!(user: user).streams.create!(kind: "income", name: "Pay", income_type: "salary", annual_amount: 90_000, tax_rate: 0)
  end

  test "a contribution and its match become one that is funded with income and has no limit" do
    migrate(:down)
    connection.execute("UPDATE retirement_plan_streams SET contribution_rate = 0.05, match_rate = 0.5, match_up_to = 0.06 WHERE id = '#{@stream.id}'")
    migrate(:up)

    assert_equal [ [ "income", "none", BigDecimal("0.05"), BigDecimal("0.025"), nil ] ],
                 connection.select_rows("SELECT funding, limit_kind, own_rate, employer_rate, account_id FROM retirement_plan_contributions WHERE stream_id = '#{@stream.id}'")
  end

  test "down puts an income's contributions together" do
    2.times { @stream.contributions.create!(own_rate: "0.05", employer_rate: "0.02") }
    migrate(:down)

    contribution, match, up_to = connection.select_rows("SELECT contribution_rate, match_rate, match_up_to FROM retirement_plan_streams WHERE id = '#{@stream.id}'").sole
    assert_equal [ BigDecimal("0.1"), BigDecimal("0.04") ], [ contribution, match * [ contribution, up_to ].min ]
  end

  private
    def connection
      ActiveRecord::Base.connection
    end

    def migrate(direction)
      ActiveRecord::Migration.suppress_messages { CreateRetirementPlanContributions.new.migrate(direction) }
      connection.schema_cache.clear!
    end
end
