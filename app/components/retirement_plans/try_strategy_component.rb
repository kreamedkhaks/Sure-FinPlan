# frozen_string_literal: true

# The button that opens a strategy the optimizer found as a What If.
class RetirementPlans::TryStrategyComponent < ViewComponent::Base
  attr_reader :plan, :settings, :goal, :name, :full_width

  # @param settings [Hash] as in RetirementPlan::Optimizer::Try
  # @param goal [String] what it was found for, which the comparison leads with
  # @param name [String] the strategy's, for assistive tech
  def initialize(plan:, settings:, goal:, name:, full_width: false)
    @plan = plan
    @settings = settings
    @goal = goal
    @name = name
    @full_width = full_width
  end
end
