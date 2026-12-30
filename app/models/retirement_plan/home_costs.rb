# What owning a home costs a month beside its mortgage: the four costs a plan
# keeps for it, and what each usually comes to for a home of its value.
module RetirementPlan::HomeCosts
  KINDS = %w[property_tax insurance upkeep association].freeze
  # The ones a mortgage payment often covers, on top of paying off the loan.
  THROUGH_MORTGAGE = %w[property_tax insurance].freeze
  RATES = Rails.application.config_for(:us_home_costs)

  # Expenses that are likely one of these under another name.
  NAMES = {
    "property_tax" => /\b(property|real estate|council) tax(es)?\b/i,
    "insurance" => /\b(home|house|homeowner'?s?|property) insurance\b/i,
    "upkeep" => /\b(home|house) (upkeep|maintenance|repairs?|improvements?)\b/i,
    "association" => /\bhoa\b|\b(homeowner'?s'?|condo) (association|fees?|dues)\b/i
  }.freeze

  module_function

  # A month of each cost there is a usual figure for: none for association
  # fees, which most homes don't have, or outside the U.S.
  def usual(value:, currency:, state: nil)
    return {} unless currency == "USD" && value.to_d.positive?

    tax = RATES[:property_tax]
    rates = { "property_tax" => tax[state.presence&.to_sym] || tax[:us], "insurance" => RATES[:insurance], "upkeep" => RATES[:upkeep] }
    rates.transform_values { |percent| (value.to_d * percent.to_d / 1200).round }
  end

  # The tax and insurance in a mortgage payment, a month: what is `paid` beyond
  # the loan's own `repayment`, split as they usually are and up to what they
  # usually come to. More than that is likely extra paid off the loan.
  def through_mortgage(paid:, repayment:, usual:)
    beyond = paid.to_d - repayment.to_d
    costs = usual.slice(*THROUGH_MORTGAGE)
    whole = costs.values.sum
    # A payment rounded up is not one with tax in it.
    return {} unless whole.positive? && beyond > [ repayment.to_d / 100, 10 ].max

    share = [ beyond / whole, 1 ].min
    costs.transform_values { |amount| (amount * share).round }
  end

  # A month's amount as a yearly share of the home's value, to the hundredth of
  # a percent; nil without a value to take it of, or when it comes to nothing.
  def rate_of(amount, value:)
    (amount.to_d * 12 / value.to_d).round(4).then { |rate| rate if rate.positive? && rate <= 1 } if value.to_d.positive?
  end

  def name_of(cost)
    I18n.t("retirement_plans.home_costs.#{cost}")
  end

  # Which of these an expense's name says it is; nil for none.
  def named(name)
    NAMES.find { |_, pattern| name.to_s.match?(pattern) }&.first
  end
end
