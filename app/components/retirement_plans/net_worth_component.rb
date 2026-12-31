# frozen_string_literal: true

# Projected net worth: today, at retirement and at the end of the plan, with
# each year's make-up beneath. Formatting only: the figures come from a
# RetirementPlan::NetWorth.
class RetirementPlans::NetWorthComponent < ViewComponent::Base
  COLUMNS = %i[savings property vehicles other debts].freeze

  attr_reader :net_worth, :currency

  # @param today [Boolean] whether today's is among the figures, for a page that
  #   doesn't have it already
  def initialize(net_worth:, currency:, today: true)
    @net_worth = net_worth
    @currency = currency
    @today = today
  end

  def today?
    @today
  end

  def rows
    [ net_worth.today, *net_worth.rows ]
  end

  # Today and the first year's end share a year, so today is named.
  def row_label(row)
    row.equal?(net_worth.today) ? t("retirement_plans.net_worth.today") : row.year.to_s
  end

  # Debts read as what they take off.
  def amount(row, column)
    money(column == :debts ? -row.debts : row.public_send(column))
  end

  def money(value)
    Money.new(value.round, currency).format(precision: 0)
  end

  def year_hint(row)
    t("retirement_plans.net_worth.year_end", year: row.year, age: row.age)
  end

  def loans_left_owing
    @loans_left_owing ||= net_worth.loans_left_owing.map(&:name).to_sentence
  end

  def assumptions
    rate = net_worth.property_rate
    property = if net_worth.own_rates.any?
      t("retirement_plans.net_worth.property_own_rates")
    else
      rate ? t("retirement_plans.net_worth.property_growing", rate: helpers.plan_percentage(rate)) : t("retirement_plans.net_worth.property_level")
    end
    t("retirement_plans.net_worth.assumptions",
      property: property, rate: helpers.number_to_percentage(RetirementPlan::NetWorth::VEHICLE_DEPRECIATION * 100, precision: 0))
  end
end
