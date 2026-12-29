# frozen_string_literal: true

# The simple FIRE figures on the Plan page: the FI number, progress towards
# it, and the savings rate.
#
# Formatting only: every figure comes from the RetirementPlan::Projection the
# caller builds with its own `as_of`.
class RetirementPlans::SummaryComponent < ViewComponent::Base
  attr_reader :projection, :currency, :unconverted_count, :plan_id

  def initialize(projection:, currency:, unconverted_count: 0, plan_id: nil)
    @projection = projection
    @currency = currency
    @unconverted_count = unconverted_count
    @plan_id = plan_id
  end

  def fi_number?
    projection.fi_number.present?
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end

  def withdrawal_rate
    helpers.number_to_percentage(projection.safe_withdrawal_rate * 100, precision: 2, strip_insignificant_zeros: true)
  end

  # Whole percent for the figure, which keeps counting past 100 once the user
  # is independent; the bar stops at 100. Both round down, so neither reads
  # 100 before #financially_independent? does, and both stop at 0.
  def progress_percent
    (projection.progress * 100).floor.clamp(0..)
  end

  def bar_percent
    (projection.bar_progress * 100).floor(1)
  end

  def savings_rate
    helpers.number_to_percentage(projection.effective_savings_rate.to_d * 100, precision: 1, strip_insignificant_zeros: true)
  end

  # A plan with its own income is told about its own lines, not transactions.
  def own_text(key)
    t(projection.own_income? ? "retirement_plans.summary.own.#{key}" : "retirement_plans.summary.#{key}")
  end

  def savings_rate_derived?
    projection.savings_rate.nil?
  end
end
