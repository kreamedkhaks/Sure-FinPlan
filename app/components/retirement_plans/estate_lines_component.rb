# frozen_string_literal: true

# What the plan leaves behind, what comes off it on the way and what is left,
# one below the other. Formatting only: the figures come from a
# RetirementPlan::Estate.
class RetirementPlans::EstateLinesComponent < ViewComponent::Base
  Line = Data.define(:key, :amount)

  attr_reader :estate

  # @param currency [String] of the estate's figures
  def initialize(estate:, currency:)
    @estate = estate
    @currency = currency
  end

  # Those that come to nothing are left out.
  def lines
    taken = %i[debts heirs_income_tax heirs_gains_tax selling_costs admin_costs federal_tax].map { |key| Line.new(key: key, amount: -estate.public_send(key)) }
    [ Line.new(key: :gross, amount: estate.gross), *taken.reject { |line| line.amount.round.zero? } ]
  end

  # Who has what is left, when it isn't all the heirs'.
  def parts
    estate.charity.round.zero? ? [] : %i[charity to_heirs].map { |key| Line.new(key: key, amount: estate.public_send(key)) }
  end

  def name_of(line)
    t("retirement_plans.estate.lines.#{line.key}")
  end

  def money(amount)
    Money.new(amount.round, @currency).format(precision: 0)
  end
end
