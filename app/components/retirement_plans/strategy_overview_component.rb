# frozen_string_literal: true

# A plan's tax strategy once it has one: what it is, what each of its modules
# does, what it changes against the same plan without it, and its years.
# Formatting only: the figures come from two RetirementPlan::StrategyPaths.
class RetirementPlans::StrategyOverviewComponent < ViewComponent::Base
  MODULE_METRICS = { "converts" => "conversions", "shields" => "shielding", "harvests" => "harvesting" }.freeze

  attr_reader :plan, :path, :without

  # @param path [RetirementPlan::StrategyPath] the plan's
  # @param without [RetirementPlan::StrategyPath] the same without its strategy
  def initialize(plan:, path:, without:)
    @plan = plan
    @path = path
    @without = without
  end

  def settings
    @settings ||= plan.strategy_settings
  end

  def on?
    plan.strategy_on
  end

  def chips
    helpers.strategy_chips(settings, plan: plan)
  end

  def active?(one)
    settings["strategy_#{one}"] && on?
  end

  def module_path(one)
    page = Planning::StrategyModulesController::PAGES.key(one)
    helpers.public_send("planning_#{page}_path", plan_id: plan.id)
  end

  # What a module moves over the plan.
  def total_of(one)
    path.figure(MODULE_METRICS.fetch(one))
  end

  def years_of(one)
    path.by_year(MODULE_METRICS.fetch(one)).to_a
  end

  # One of the page's two charts, which each show any metric.
  def impact(place, metric: nil)
    RetirementPlans::StrategyImpactComponent.new(
      metric: metric || TaxStrategySection::IMPACTS.fetch(place),
      path: path, other: without, currency: plan.user.family.currency, id: "strategy-impact-#{place}",
      href: ->(one) { Rails.application.routes.url_helpers.impact_planning_tax_strategy_path(place: place, metric: one, plan_id: plan.id) }
    )
  end

  # Every metric that has anything in it, for the table of years.
  def table_metrics
    @table_metrics ||= RetirementPlan::StrategyPath::METRICS.keys.select { |metric| path.by_year(metric).values.any?(&:nonzero?) }
  end

  def rows
    path.simulation.rows
  end

  def amount(metric, row)
    figure = path.by_year(metric).fetch(row.year)
    metric == "effective_rate" ? helpers.number_to_percentage(figure * 100, precision: 1) : money(figure)
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  def short(amount)
    helpers.short_money(Money.new(amount, plan.user.family.currency))
  end
end
