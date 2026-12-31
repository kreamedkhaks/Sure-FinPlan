# frozen_string_literal: true

# Two plans' answers beside each other, with the difference. Formatting only:
# the figures come from a RetirementPlan::Comparison.
class RetirementPlans::ComparisonComponent < ViewComponent::Base
  Line = Data.define(:key, :first, :second, :difference)
  # The line that has what a RetirementPlan::Optimizer goal goes by.
  GOAL_LINES = { "estate" => :net_estate, "taxes" => :taxes, "net_worth" => :at_end, "health" => :health }.freeze

  attr_reader :comparison, :currency, :goal

  # @param goal [String, nil] the optimizer goal the second plan's strategy was
  #   found for, which then comes first
  # @param measure [String, nil] what the chart of a strategy shows
  def initialize(comparison:, currency:, goal: nil, measure: nil)
    @comparison = comparison
    @currency = currency
    @goal = goal
    @measure = measure
  end

  # The goal's own line first.
  def lines
    all_lines.partition { |line| line.key == GOAL_LINES[goal] }.flatten
  end

  def strategy_name
    helpers.tax_strategy_name(comparison.second.plan.strategy_settings)
  end

  def strategy_details
    helpers.tax_strategy_details(comparison.second.plan.strategy_settings, plan: comparison.second.plan, usual_order: comparison.first.plan.withdrawal_order)
  end

  # What the strategy does for the goal it was found for, in words.
  def headline
    amount = comparison.difference(GOAL_LINES[goal])&.round if goal
    return if amount.nil?

    t("retirement_plans.comparison.goals.#{goal}.#{amount.zero? ? "same" : amount.positive? ? "more" : "less"}", amount: money(amount.abs))
  end

  # A strategy being tried is charted by what it changes; nil for other plans.
  def strategy_chart
    return unless comparison.trial?

    saved, path = comparison.first.path, comparison.second.path
    return unless saved && path

    RetirementPlans::StrategyChartComponent.new(
      path: path, saved: saved, name: strategy_name, saved_name: plan_names.first, currency: currency, measure: @measure || goal, accounts: helpers.plan_account_names(comparison.first.plan),
      href: ->(measure) { planning_comparison_path(first: comparison.first.plan.id, second: comparison.second.plan.id, goal: goal, measure: measure) }
    )
  end

  def all_lines
    [
      line(:retirement, difference: years(comparison.difference(:retirement_year))) { |side| retirement(side) },
      line(:at_retirement, difference: change(comparison.difference(:at_retirement))) { |side| money(side.at_retirement) },
      line(:at_end, difference: change(comparison.difference(:at_end))) { |side| money(side.at_end) },
      line(:net_estate, difference: change(comparison.difference(:net_estate))) { |side| money(side.net_estate) },
      *(line(:taxes, difference: change(comparison.difference(:taxes))) { |side| money(side.taxes) } if either?(&:taxes)),
      *(line(:health, difference: change(comparison.difference(:health))) { |side| money(side.health) } if either?(&:health)),
      *(line(:penalties, difference: change(comparison.difference(:penalties))) { |side| money(side.penalties) } if either? { |side| side.penalties&.positive? })
    ]
  end

  def plan_names
    [ comparison.first, comparison.second ].map { |side| helpers.plan_name(side.plan) }
  end

  # Both plans' portfolios, when both have one to draw.
  def chart
    first, second = comparison.first, comparison.second
    return unless first.simulation && second.simulation

    RetirementPlans::ProjectionChartComponent.new(
      id: "plan-comparison-chart", simulation: first.simulation, currency: currency, name: plan_names.first,
      markers: RetirementPlans::Marker.all(simulation: first.simulation, milestones: first.outlook.milestones, fi_number: first.outlook.fi_number, own: first.plan.custom_milestones),
      compared: second.simulation, compared_name: plan_names.second
    )
  end

  # The plans that have nothing to project, and so no figures.
  def unprojected
    [ comparison.first, comparison.second ].select { |side| side.simulation.nil? }.map { |side| helpers.plan_name(side.plan) }
  end

  def money(amount)
    amount ? Money.new(amount.round, currency).format(precision: 0) : none
  end

  # A signed amount, so more and less read apart without colour.
  def change(amount)
    return none if amount.nil?

    amount.round.positive? ? "+#{money(amount)}" : money(amount)
  end

  private
    def either?(&figure)
      [ comparison.first, comparison.second ].any?(&figure)
    end

    def line(key, difference:)
      Line.new(key: key, first: yield(comparison.first), second: yield(comparison.second), difference: difference)
    end

    def retirement(side)
      side.retirement_year ? t("retirement_plans.comparison.year_at_age", year: side.retirement_year, age: side.retirement_age) : none
    end

    def years(count)
      return none if count.nil?
      return t("retirement_plans.comparison.same") if count.zero?

      t("retirement_plans.comparison.#{count.positive? ? "later" : "earlier"}", count: count.abs)
    end

    def none
      t("retirement_plans.comparison.none")
    end
end
