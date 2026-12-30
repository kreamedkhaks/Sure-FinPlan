# frozen_string_literal: true

# The rates taken off the plan's estate, being changed, beside what they leave.
# Given a block, that is the panel they are changed in. Formatting only: the
# figures come from a RetirementPlan::Estate.
class RetirementPlans::EstateSectionComponent < ViewComponent::Base
  attr_reader :estate

  # @param estate [RetirementPlan::Estate, nil] nil for a plan with nothing to project
  # @param saved [RetirementPlan::Estate, nil] as the plan was saved, where
  #   `estate` has changes that aren't
  # @param preview [Boolean] only what they leave, for its Turbo frame
  # @param errors [Array<String>] why the changes can't be drawn
  def initialize(estate:, currency:, saved: nil, preview: false, errors: [])
    @estate = estate
    @currency = currency
    @saved = saved
    @preview = preview
    @errors = errors
  end

  def outlook_options
    { figures: figures, chart_title: t("retirement_plans.estate.breakdown"), errors: @errors }
  end

  def figures
    return [] if estate.nil?

    value, was = [ estate, @saved ].map { |one| one && money(one.net) }
    [ RetirementPlans::SectionComponent::Figure.new(label: t("retirement_plans.estate.lines.net"), value: value, hint: (t("planning.sections.was", amount: was) if was && was != value)) ]
  end

  private
    def money(amount)
      Money.new(amount.round, @currency).format(precision: 0)
    end
end
