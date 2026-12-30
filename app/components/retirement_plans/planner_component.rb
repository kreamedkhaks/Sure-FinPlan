# frozen_string_literal: true

# The planner's chart, milestones and year-by-year table, or some of them. What
# keeps the plan from being drawn is said where the chart would be. A block goes
# before the chart, for the page's figures.
#
# Formatting only: every figure comes from the RetirementPlan::Simulation
# (and, in FIRE mode, the RetirementPlan::Solver result) the controller built
# with its one reference date, `as_of`, and so does `spending`: :present, :missing
# (nothing to fund from the retirement year on) or :unconverted (only spending
# with no exchange rate yet).
class RetirementPlans::PlannerComponent < ViewComponent::Base
  SECTIONS = %i[chart milestones table].freeze

  attr_reader :compared, :plan, :simulation, :solution, :currency, :milestones, :spending, :as_of, :fi_number, :heading

  # @param fi_number [BigDecimal, nil] what the milestones are measured against
  # @param heading [Symbol] :h1 where it titles the page
  # @param sections [Array<Symbol>] which of SECTIONS to show
  # @param compared [RetirementPlan::Simulation, nil] the saved plan, where the
  #   one shown has changes that are not saved
  # @param adjustable [Boolean] whether the page has the plan's inputs beside it
  # @param large [Boolean] a taller chart, where the page is about it
  def initialize(plan:, simulation:, solution:, currency:, as_of:, spending: :present, milestones: [], fi_number: nil, heading: :h2,
                 sections: SECTIONS, compared: nil, adjustable: false, large: false)
    @plan = plan
    @as_of = as_of
    @simulation = simulation
    @solution = solution
    @currency = currency
    @spending = spending
    @milestones = milestones
    @fi_number = fi_number
    @heading = heading
    @sections = sections
    @compared = compared
    @adjustable = adjustable
    @large = large
  end

  def section?(name)
    @sections.include?(name)
  end

  def adjustable?
    @adjustable
  end

  # Dragging sets a retirement date, which a FIRE plan works out instead.
  def draggable?
    adjustable? && !fire?
  end

  # The chart with its range is of the saved plan.
  def chart_src
    return if compared || !plan.persisted?

    helpers.chart_retirement_plan_path(as_of: as_of.iso8601, plan_id: plan.id, adjustable: (1 if draggable?), large: (1 if @large))
  end

  # The path to a year's months, of the saved plan as well.
  def months_path
    return if chart_src.nil?

    ->(year) { helpers.months_retirement_plan_path(year: year, plan_id: plan.id, as_of: as_of.iso8601) }
  end

  def plot_height
    @large ? RetirementPlans::ProjectionChartComponent::LARGE_PLOT_HEIGHT : RetirementPlans::ProjectionChartComponent::PLOT_HEIGHT
  end

  # A plan's living costs are filled in when it is first saved, so until then
  # it has none to ask about.
  def needs_text
    first_save = adjustable? && missing_input == :retirement_spending && plan.streams_seeded_on.nil?
    t("retirement_plans.planner.needs.#{first_save ? :first_save : missing_input}")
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
    return :retirement_year if fire? && solution.retirement_year.nil?

    nil
  end

  # Retiring now is on 1 January of this year, as is a date that is past.
  def retirement_on
    simulation.retirement_on || Date.new(simulation.retirement_year, 1, 1)
  end

  # The milestones, with retirement.
  def markers
    return [] if simulation.nil?

    @markers ||= RetirementPlans::Marker.all(simulation: simulation, milestones: milestones, fi_number: fi_number, own: plan.custom_milestones)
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

  def listed
    markers.select { |marker| marker.kind.in?(%i[milestone own]) }
  end

  # The milestones reached within the plan, by the year they land in.
  def milestones_in(year)
    @milestones_by_year ||= listed.select(&:year).group_by(&:year)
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
      year: l(retirement_on, format: :month_year), end_age: plan.end_age)
  end

  def milestone_name(milestone)
    milestone.name || t("retirement_plans.planner.milestones.names.#{milestone.key}")
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end
end
