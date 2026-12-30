# frozen_string_literal: true

# What a plan's strategy moves to a Roth, year by year. Formatting only: the
# figures come from the simulation's records.
class RetirementPlans::ConversionsComponent < ViewComponent::Base
  Row = Data.define(:year, :age, :converted, :taxes)

  attr_reader :plan, :simulation

  def initialize(plan:, simulation:)
    @plan = plan
    @simulation = simulation
  end

  def render?
    rows.any?
  end

  def rows
    @rows ||= (simulation.accounts ? simulation.records : []).reject { |record| record.converted.empty? }.map do |record|
      Row.new(year: record.year, age: record.year - simulation.birth_year, converted: record.converted.values.sum / simulation.inflation_to_end_of(record.year),
              taxes: simulation.taxes_in(record.year).total)
    end
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end
end
