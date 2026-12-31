# frozen_string_literal: true

# What a plan's income changes about the price of its health insurance, year by
# year. Formatting only: the figures come from the simulation.
class RetirementPlans::HealthCostsComponent < ViewComponent::Base
  Row = Data.define(:year, :age, :subsidy, :surcharge)

  attr_reader :plan, :simulation

  def initialize(plan:, simulation:)
    @plan = plan
    @simulation = simulation
  end

  def render?
    plan.health_coverage?
  end

  def rows
    @rows ||= simulation.rows.filter_map do |row|
      bill = simulation.taxes_in(row.year)
      Row.new(year: row.year, age: row.age, subsidy: bill.subsidy, surcharge: bill.surcharge) if bill.subsidy >= 1 || bill.surcharge >= 1
    end
  end

  def subsidy?
    plan.health_coverage?(:marketplace)
  end

  def surcharge?
    plan.health_coverage?(:medicare)
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end
end
