# frozen_string_literal: true

# What a tax strategy does to the plan's chance of success. Both are shares, nil
# where the plan has nothing to simulate.
class RetirementPlans::StrategyChanceComponent < ViewComponent::Base
  # A smaller difference is the luck of the simulated markets.
  NOTABLE = 0.005

  def initialize(with:, without:)
    @with = with
    @without = without
  end

  def known?
    @with && @without
  end

  def rates
    { with: @with, without: @without }
  end

  def headline
    change = @with - @without
    return t("retirement_plans.strategy_overview.chance_same") if change.abs < NOTABLE

    t("retirement_plans.strategy_overview.chance_#{change.positive? ? "more" : "less"}", points: helpers.number_with_precision(change.abs * 100, precision: 0))
  end

  def percent(rate)
    helpers.number_to_percentage(rate * 100, precision: 0)
  end
end
