# frozen_string_literal: true

# One year of a plan month by month, with the way to the years beside it. The
# figures come from RetirementPlan::Simulation#months_in.
class RetirementPlans::MonthsComponent < ViewComponent::Base
  attr_reader :plan, :simulation, :year, :as_of, :currency

  def initialize(plan:, simulation:, year:, as_of:, currency:, markers: [])
    @plan = plan
    @simulation = simulation
    @year = year
    @as_of = as_of
    @currency = currency
    @markers = markers
  end

  def months
    @months ||= simulation.months_in(year)
  end

  def title
    t("retirement_plans.planner.milestones.in_year", year: year, age: year - simulation.birth_year)
  end

  # The path to a year beside this one; nil past either end of the plan.
  def path_to(other)
    helpers.months_retirement_plan_path(year: other, plan_id: plan.id, as_of: as_of.iso8601) if other.between?(simulation.first_year, simulation.last_year)
  end

  def month_name(month)
    I18n.l(Date.new(year, month.month, 1), format: "%B")
  end

  # What happens in a month, by name.
  def markers_in(month)
    @markers.select { |marker| marker.year == year && marker.month == month.month }
            .map { |marker| marker.name || t("retirement_plans.planner.milestones.names.#{marker.key}") }
  end

  # Whether a month needs more than the plan can take out.
  def short?(month)
    month.short >= RetirementPlan::Stretch::SLACK
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end
end
