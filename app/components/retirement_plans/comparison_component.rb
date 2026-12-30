# frozen_string_literal: true

# Two plans' answers beside each other, with the difference. Formatting only:
# the figures come from a RetirementPlan::Comparison.
class RetirementPlans::ComparisonComponent < ViewComponent::Base
  Line = Data.define(:key, :first, :second, :difference)

  attr_reader :comparison, :currency

  def initialize(comparison:, currency:)
    @comparison = comparison
    @currency = currency
  end

  def lines
    [
      line(:retirement, difference: years(comparison.difference(:retirement_year))) { |side| retirement(side) },
      line(:at_retirement, difference: change(comparison.difference(:at_retirement))) { |side| money(side.at_retirement) },
      line(:at_end, difference: change(comparison.difference(:at_end))) { |side| money(side.at_end) },
      line(:net_estate, difference: change(comparison.difference(:net_estate))) { |side| money(side.net_estate) },
      *(line(:taxes, difference: change(comparison.difference(:taxes))) { |side| money(side.taxes) } if either?(&:taxes)),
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
