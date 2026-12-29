# frozen_string_literal: true

# The planner's outcome, chart, milestones and year-by-year table. A block goes
# under the outcome, for figures the page puts before the chart.
#
# Formatting only: every figure comes from the RetirementPlan::Simulation
# (and, in FIRE mode, the RetirementPlan::Solver result) the controller built
# with its one reference date, `as_of`, and so does `spending`: :present, :missing
# (nothing to fund from the retirement year on) or :unconverted (only spending
# with no exchange rate yet).
class RetirementPlans::PlannerComponent < ViewComponent::Base
  attr_reader :plan, :simulation, :solution, :currency, :milestones, :spending, :as_of, :fi_number, :heading

  # @param fi_number [BigDecimal, nil] what the milestones are measured against
  # @param heading [Symbol] the outcome's heading level, :h1 where it titles the page
  def initialize(plan:, simulation:, solution:, currency:, as_of:, spending: :present, milestones: [], fi_number: nil, table: true, heading: :h2)
    @plan = plan
    @as_of = as_of
    @simulation = simulation
    @solution = solution
    @currency = currency
    @spending = spending
    @milestones = milestones
    @fi_number = fi_number
    @heading = heading
    @table = table
  end

  # The year-by-year table; a summary page leaves it to the planner.
  def table?
    @table && rows.any?
  end

  def fire?
    plan.mode == "fire"
  end

  # What stops the page from showing a table, if anything.
  def missing_input
    return :birth_year if plan.birth_year.nil?
    return :retirement_date if !fire? && plan.retirement_date.nil?
    return :years unless years_to_plan?
    return :spending_unconverted if spending == :unconverted
    return :retirement_spending if spending == :missing
    # Anything else that leaves nothing to show.
    return :years if fire? ? solution.nil? : simulation.nil?

    nil
  end

  # Which answer the headline gives; its data attribute is the same, dashed.
  def outcome
    if fire?
      solution.retirement_year ? :fire : :fire_unreachable
    else
      simulation.survives? ? :lasts : :runs_out
    end
  end

  def headline
    age = { fire: solution&.retirement_age, runs_out: simulation&.depletion_age }.fetch(outcome, plan.end_age)
    tone = outcome.in?(%i[fire lasts]) ? "text-success" : "text-warning"
    helpers.t("retirement_plans.planner.headline.#{outcome}_html", age: tag.span(age, class: tone))
  end

  def outcome_detail
    if outcome == :fire_unreachable
      t("retirement_plans.planner.outcome.fire_unreachable", end_age: plan.end_age, age: solution.depletion_age)
    else
      t("retirement_plans.planner.retiring", date: I18n.l(retirement_on, format: :month_year),
                                             age: simulation.retirement_year - plan.birth_year, end_age: plan.end_age)
    end
  end

  # FIRE retires on 1 January of the year it finds, as does a plan whose date
  # is past.
  def retirement_on
    simulation.retirement_on || Date.new(simulation.retirement_year, 1, 1)
  end

  # The milestones, with retirement and the year the money runs out.
  def markers
    @markers ||= milestones.map { |milestone| RetirementPlans::Marker.for(milestone, current_assets: simulation.current_assets, fi_number: fi_number) } + [
      marker(:retirement, simulation.retirement_year),
      (marker(:depletion, simulation.depletion_year) if simulation.depletion_year)
    ].compact
  end

  # The plan's years, and for a traditional plan a retirement no later
  # than the end age.
  def years_to_plan?
    plan.years_to_plan?(as_of: as_of) && (fire? || plan.retirement_date.year <= plan.birth_year + plan.end_age)
  end

  def rows
    simulation&.rows || []
  end

  def row_attributes(row)
    { data: { year: row.year, retired: (true if simulation.retired_in?(row.year)) }.compact }
  end

  def row_class(row)
    "bg-warning/10" if row.year == simulation.depletion_year
  end

  # The milestones reached within the plan, by the year they land in.
  def milestones_in(year)
    @milestones_by_year ||= milestones.select(&:year).group_by(&:year)
    @milestones_by_year.fetch(year, [])
  end

  def coast?
    milestones.any? { |milestone| milestone.key == "coast" }
  end

  # The day Coast FI is measured to: the plan's date, or in FIRE mode
  # 1 January of its year.
  def coast_hint
    date = fire? ? plan.retirement_date.beginning_of_year : plan.retirement_date
    t("retirement_plans.planner.milestones.coast_hint", date: I18n.l(date, format: :long))
  end

  # A FIRE year only needs the money to last to the end age, counting income
  # such as a pension and spending that stops, so it can come before the
  # portfolio reaches the FI number. Said when it does, so the two figures
  # don't read as a contradiction.
  def fi_before_fi_number?
    fire? && solution.retirement_year.present? &&
      milestones.any? { |milestone| milestone.key == "fi_100" && milestone.year.nil? && !milestone.reached_already }
  end

  def fi_before_fi_number_note
    rate = plan.safe_withdrawal_rate
    t("retirement_plans.planner.milestones.fire_before_fi_number",
      multiple: helpers.number_with_precision(1 / rate, precision: 1, strip_insignificant_zeros: true),
      rate: helpers.number_to_percentage(rate * 100, precision: 2, strip_insignificant_zeros: true),
      year: solution.retirement_year, end_age: plan.end_age)
  end

  def milestone_name(milestone)
    t("retirement_plans.planner.milestones.names.#{milestone.key}")
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end

  private
    def marker(kind, year)
      RetirementPlans::Marker.new(key: kind.to_s, kind: kind, year: year, age: year - plan.birth_year)
    end
end
