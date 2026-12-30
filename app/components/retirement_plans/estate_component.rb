# frozen_string_literal: true

# What the plan leaves behind, under the list of what the user owns.
class RetirementPlans::EstateComponent < ViewComponent::Base
  attr_reader :plan, :estate

  # @param estate [RetirementPlan::Estate, nil] nil for a plan with nothing to project
  def initialize(plan:, estate:)
    @plan = plan
    @estate = estate
  end

  def render?
    estate.present?
  end
end
