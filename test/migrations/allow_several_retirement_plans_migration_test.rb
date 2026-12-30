# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261229190000_allow_several_retirement_plans")

# `up` makes every saved plan its user's main one, and `down` refuses to choose
# which of several plans to lose. The schema changes roll back with the test's
# transaction.
class AllowSeveralRetirementPlansMigrationTest < ActiveSupport::TestCase
  setup do
    RetirementPlan.delete_all
    @plan = RetirementPlan.create!(user: users(:family_admin))
  end

  teardown { RetirementPlan.reset_column_information }

  test "down then up keeps the plan, as the main one, and restores the schema" do
    before = shape

    migrate(:down)
    assert_equal [ [ "index_retirement_plans_on_user_id", nil ] ], shape[:indexes].select { |name, _| name.include?("user_id") }
    migrate(:up)

    assert_equal before, shape
    assert_equal [ [ @plan.id, true ] ], connection.select_rows("SELECT id, main FROM retirement_plans")
  end

  test "down refuses while a user has more than their main plan" do
    @plan.copy!(name: "Earlier")

    assert_raises(ActiveRecord::IrreversibleMigration) { migrate(:down) }
    assert_equal 2, RetirementPlan.count
  end

  private
    def connection = ActiveRecord::Base.connection

    def migrate(direction)
      ActiveRecord::Migration.suppress_messages { AllowSeveralRetirementPlans.new.migrate(direction) }
    end

    def shape
      {
        columns: connection.columns("retirement_plans").map(&:name).sort,
        indexes: connection.indexes("retirement_plans").map { |index| [ index.name, index.where ] }.sort,
        constraints: connection.check_constraints("retirement_plans").map(&:name).sort,
        foreign_keys: connection.foreign_keys("retirement_plans").map(&:column).sort
      }
    end
end
