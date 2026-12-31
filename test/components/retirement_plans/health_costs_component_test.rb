require "test_helper"

class RetirementPlans::HealthCostsComponentTest < ViewComponent::TestCase
  setup do
    travel_to Date.new(2027, 1, 1)
    RetirementPlan.where(user: users(:family_admin)).delete_all
    @plan = RetirementPlan.create!(user: users(:family_admin), birth_year: 1965, end_age: 70, retirement_date: Date.current, streams_seeded_on: Date.current, tax_by_bracket: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 20_000)
  end

  test "lists the years whose income changes the price" do
    @plan.streams.create!(kind: "expense", preset: "marketplace", name: "Insurance", annual_amount: 14_000, end_year: 2029)
    # Below the poverty level there is no subsidy.
    @plan.streams.create!(kind: "income", income_type: "pension", name: "Pension", annual_amount: 30_000)
    show

    assert_selector "#plan-health-costs-years tr[data-year='2027']", text: "$"
    assert_no_selector "tr[data-year='2030']"
    assert_text I18n.t("retirement_plans.health_costs.subsidy")
    assert_no_text I18n.t("retirement_plans.health_costs.surcharge")
  end

  test "says when none does" do
    @plan.streams.create!(kind: "expense", preset: "medicare", name: "Medicare", annual_amount: 3_000, start_year: 2030)
    show

    assert_selector "[data-health-costs-none]"
  end

  test "is left out of a plan without such insurance" do
    show
    assert_no_selector "#plan-health-costs"
  end

  private
    def show
      simulation = @plan.reload.simulation(as_of: Date.current)
      render_inline RetirementPlans::HealthCostsComponent.new(plan: @plan, simulation: simulation)
    end
end
