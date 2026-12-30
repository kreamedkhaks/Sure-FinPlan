class AddHomeCostsToRetirementPlanStreams < ActiveRecord::Migration[8.1]
  COSTS = %w[property_tax insurance upkeep association].freeze

  # Which cost of owning the property in `account_id` an expense is.
  def up
    add_column :retirement_plan_streams, :home_cost, :string
    add_check_constraint :retirement_plan_streams, "home_cost IS NULL OR home_cost IN (#{list(COSTS)})", name: "chk_retirement_plan_streams_home_cost"
    add_index :retirement_plan_streams, %i[retirement_plan_id account_id home_cost], unique: true, where: "home_cost IS NOT NULL",
                                                                                    name: "idx_retirement_plan_streams_home_costs_unique"
    allow_sources %w[seeded_living_costs seeded_loan seeded_home manual]
  end

  def down
    execute "UPDATE retirement_plan_streams SET source = 'manual' WHERE source = 'seeded_home'"
    allow_sources %w[seeded_living_costs seeded_loan manual]
    remove_index :retirement_plan_streams, name: "idx_retirement_plan_streams_home_costs_unique"
    remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_home_cost"
    remove_column :retirement_plan_streams, :home_cost
  end

  private
    def allow_sources(sources)
      remove_check_constraint :retirement_plan_streams, name: "chk_retirement_plan_streams_source"
      add_check_constraint :retirement_plan_streams, "source IN (#{list(sources)})", name: "chk_retirement_plan_streams_source"
    end

    def list(values)
      values.map { |value| connection.quote(value) }.join(", ")
    end
end
