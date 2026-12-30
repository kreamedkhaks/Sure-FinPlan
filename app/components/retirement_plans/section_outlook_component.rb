# frozen_string_literal: true

# What a step of the plan comes to: its figures over its chart. In a Turbo frame
# of its own, so a change being made beside it can draw it again.
class RetirementPlans::SectionOutlookComponent < ViewComponent::Base
  FRAME = "plan-section-outlook"

  renders_one :chart

  attr_reader :figures, :chart_title, :chart_hint, :errors, :texts

  # @param errors [Array<String>] why the change being made can't be drawn
  # @param texts [Hash] what the rows of the panel beside it now say, by step
  def initialize(figures:, chart_title: nil, chart_hint: nil, errors: [], texts: {})
    @figures = figures
    @chart_title = chart_title
    @chart_hint = chart_hint
    @errors = errors
    @texts = texts
  end

  def render?
    figures.any? || chart? || errors.any?
  end
end
