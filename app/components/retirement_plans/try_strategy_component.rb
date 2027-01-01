# frozen_string_literal: true

# The button that opens a strategy as a What If.
class RetirementPlans::TryStrategyComponent < ViewComponent::Base
  attr_reader :plan, :settings, :name, :variant, :size

  # @param settings [Hash] as in RetirementPlan::Optimizer::Try, which follows no milestones
  # @param name [String] the strategy's, for assistive tech
  def initialize(plan:, settings:, name:, variant: "secondary", size: "md")
    @plan = plan
    @settings = settings
    @name = name
    @variant = variant
    @size = size
  end
end
