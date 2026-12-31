# frozen_string_literal: true

# The tax of each of a plan's years, with the share of income it takes and what
# the next dollar would pay. Each opens on how it adds up, unless what is shown
# isn't the saved plan (`linked` false).
class RetirementPlans::TaxYearsComponent < ViewComponent::Base
  attr_reader :plan, :simulation, :as_of

  def initialize(plan:, simulation:, as_of:, linked: true)
    @plan = plan
    @simulation = simulation
    @as_of = as_of
    @linked = linked
  end

  def linked?
    @linked && plan.persisted?
  end

  def years
    @years ||= simulation.whole_years.map { |year| simulation.tax_year(year) }
  end

  def path_to(year)
    helpers.tax_year_retirement_plan_path(year: year, plan_id: plan.id, as_of: as_of.iso8601)
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  def rate(share)
    helpers.number_to_percentage(share * 100, precision: 1, strip_insignificant_zeros: true)
  end
end
