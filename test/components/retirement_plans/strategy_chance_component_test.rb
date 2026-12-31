require "test_helper"

class RetirementPlans::StrategyChanceComponentTest < ViewComponent::TestCase
  test "says how many points a strategy moves the chance by, and nothing about luck" do
    { [ 0.68, 0.67 ] => "1 point higher", [ 0.60, 0.67 ] => "7 points lower", [ 0.671, 0.67 ] => I18n.t("retirement_plans.strategy_overview.chance_same") }.each do |(with, without), text|
      render_inline RetirementPlans::StrategyChanceComponent.new(with: with, without: without)
      assert_text text
    end
  end
end
