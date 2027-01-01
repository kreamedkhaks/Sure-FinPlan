# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261229230000_create_retirement_plan_milestones")
require Rails.root.join("db/migrate/20261230060000_add_account_to_retirement_plan_milestone_criteria")
require Rails.root.join("db/migrate/20261230170000_add_month_to_retirement_plan_milestone_criteria")
require Rails.root.join("db/migrate/20261230220000_add_part_time_milestones_to_retirement_plan_streams")
require Rails.root.join("db/migrate/20261231130100_add_tax_home_to_retirement_plan_milestones")
require Rails.root.join("db/migrate/20270101200000_add_milestones_to_retirement_plan_purchases")
require Rails.root.join("db/migrate/20270101210000_add_milestones_to_tax_strategies")

# Rolling back and forward again leaves the milestone tables and the streams'
# links to them as they were. The changes roll back with the test.
class CreateRetirementPlanMilestonesMigrationTest < ActiveSupport::TestCase
  TABLES = %w[retirement_plan_milestones retirement_plan_milestone_criteria].freeze

  test "down removes the tables and links, and up puts them back" do
    # Later migrations roll back first.
    migrate(:down, AddMilestonesToTaxStrategies)
    migrate(:down, AddMilestonesToRetirementPlanPurchases)
    migrate(:down, AddTaxHomeToRetirementPlanMilestones)
    migrate(:down, AddPartTimeMilestonesToRetirementPlanStreams)
    migrate(:down, AddMonthToRetirementPlanMilestoneCriteria)
    migrate(:down, AddAccountToRetirementPlanMilestoneCriteria)
    before = shape

    migrate(:down)
    connection.schema_cache.clear!
    assert_empty TABLES & connection.tables
    assert_empty connection.columns("retirement_plan_streams").map(&:name).grep(/milestone|at_retirement|_edge|offset_years/)

    migrate(:up)
    assert_equal before, shape
  end

  private
    def connection
      ActiveRecord::Base.connection
    end

    def migrate(direction, migration = CreateRetirementPlanMilestones)
      ActiveRecord::Migration.suppress_messages { migration.new.migrate(direction) }
    end

    def shape
      connection.schema_cache.clear!
      [ *TABLES, "retirement_plan_streams" ].index_with do |table|
        {
          columns: connection.columns(table).map { |column| [ column.name, column.sql_type, column.default, column.null ] }.sort_by(&:first),
          keys: connection.foreign_keys(table).map { |key| [ key.column, key.to_table, key.on_delete ] }.sort_by(&:first),
          checks: connection.check_constraints(table).map(&:name).sort
        }
      end
    end
end
