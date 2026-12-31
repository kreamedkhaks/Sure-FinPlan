require "test_helper"

class RetirementPlans::OptimizerComponentTest < ViewComponent::TestCase
  setup do
    @plan = RetirementPlan.new(user: users(:family_admin), birth_year: 1965, tax_by_bracket: true)
    @plan.stubs(:account_pool).returns(stub(pool: stub(pots: [])))
  end

  test "says how much of a gain comes from money sitting idle" do
    show current: try(net_estate: 5_000_000), best: try(net_estate: 6_900_000), idle: idle(gain: 500_000)

    assert_text I18n.t("retirement_plans.optimizer.better.estate", amount: "$1,900,000")
    assert_selector "[data-optimizer-idle]", text: "$1,400,000"
    assert_selector "[data-optimizer-idle]", text: "$500,000"
    assert_selector "[data-optimizer-idle]", text: accounts(:depository).name
    assert_selector "[data-optimizer-idle]", text: "0.1%"
  end

  test "says so when all of it does" do
    show current: try(net_estate: 5_000_000), best: try(net_estate: 6_900_000), idle: idle(gain: -20_000)

    assert_selector "[data-optimizer-idle]", text: "wouldn't add anything"
  end

  test "leaves out a small part, and money that isn't idle" do
    [ idle(gain: 1_850_000), idle(gain: 2_000_000), nil ].each do |held|
      show current: try(net_estate: 5_000_000), best: try(net_estate: 6_900_000), idle: held
      assert_no_selector "[data-optimizer-idle]"
    end
  end

  test "makes no comment on money running out" do
    show current: try(net_estate: 100_000, lasts: false, depletion_year: 2040), best: try(net_estate: 90_000), idle: nil

    assert_selector "[data-optimizer-headline]", text: I18n.t("retirement_plans.optimizer.found")
    assert_no_text(/runs out|last to|2040/)
  end

  private
    def show(current:, best:, idle:)
      results = RetirementPlan::OptimizerCache::Results.new(current: current, without: nil, best: [ best ], idle: idle)
      render_inline RetirementPlans::OptimizerComponent.new(plan: @plan, results: results, goal: "estate")
    end

    def idle(gain:)
      RetirementPlan::Optimizer::Idle.new(held_in: accounts(:depository).id, growth_rate: 0.001.to_d, invested_in: accounts(:investment).id, gain: gain)
    end

    def try(net_estate:, lasts: true, depletion_year: nil)
      settings = { "strategy_bracket" => 12, "strategy_converts" => true, "strategy_shields" => false, "conversions_from_age" => nil, "conversions_until_age" => nil,
                   "conversions_yearly_cap" => nil, "withdrawal_order" => [] }
      RetirementPlan::Optimizer::Try.new(settings: settings, lasts: lasts, depletion_year: depletion_year, net_estate: net_estate, taxes: 100_000, net_worth: net_estate, penalties: 0)
    end
end
