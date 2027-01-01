# frozen_string_literal: true

# One module of a plan's tax strategy: its settings, what it moves each year and
# out of which accounts, and what it changes against the same strategy without
# it. Formatting only: the figures come from two RetirementPlan::StrategyPaths.
class RetirementPlans::StrategyModuleComponent < ViewComponent::Base
  # Accounts are told apart by shade, further apart than the chart's own parts.
  FADE = 0.45
  PALEST = 0.2

  Source = Data.define(:name, :total, :years, :opacity)

  attr_reader :plan, :page, :path, :without, :order

  # @param page [String] one of Planning::StrategyModulesController::PAGES
  # @param path [RetirementPlan::StrategyPath] the plan's
  # @param without [RetirementPlan::StrategyPath] the same without this module
  # @param accounts [Hash] the accounts' names by id
  # @param order [RetirementPlans::WithdrawalOrderComponent, nil] for a card that
  #   leads to it on the page, in place of the accounts
  def initialize(plan:, page:, path:, without:, accounts:, order: nil)
    @plan = plan
    @page = page
    @path = path
    @without = without
    @accounts = accounts
    @order = order
  end

  def one
    Planning::StrategyModulesController::PAGES.fetch(page)
  end

  def name
    t("tax_strategies.modules.#{one}.name")
  end

  def text(key, **values)
    t("retirement_plans.strategy_module.#{one}.#{key}", **values)
  end

  def settings
    @settings ||= plan.strategy_settings
  end

  # Why the module does nothing, if it is because of a switch.
  def off_text
    return t("retirement_plans.strategy_module.strategy_off") unless plan.strategy_on

    t("retirement_plans.strategy_module.module_off") unless settings["strategy_#{one}"]
  end

  def chips
    helpers.strategy_module_chips(settings, one, plan: plan)
  end

  def metric
    RetirementPlans::StrategyOverviewComponent::MODULE_METRICS.fetch(one)
  end

  def total
    path.figure(metric)
  end

  # What it moves by year, and in how many of them.
  def moved
    path.by_year(metric)
  end

  def active_years
    moved.values.count { |amount| amount.round.positive? }
  end

  # The accounts it draws on, the most first.
  def sources
    @sources ||= path.moved_by_account(one).each_with_index.map do |(id, years), index|
      Source.new(name: @accounts.fetch(id), total: years.values.sum, years: years, opacity: [ 1 - index * FADE, PALEST ].max.round(2))
    end
  end

  def segments
    sources.map { |source| { label: source.name, weight: (source.total / total * 100).to_f, color: "color-mix(in srgb, var(--color-planning) #{(source.opacity * 100).round}%, transparent)" } }
  end

  def impact(place, metric: nil)
    routes, topic = Rails.application.routes.url_helpers, page
    RetirementPlans::StrategyImpactComponent.new(
      metric: metric || TaxStrategySection::IMPACTS.fetch(place), path: path, other: without, currency: plan.user.family.currency, id: "module-impact-#{place}",
      name: I18n.t("retirement_plans.strategy_module.#{one}.with"), other_name: I18n.t("retirement_plans.strategy_module.#{one}.without"),
      subject: I18n.t("retirement_plans.strategy_module.#{one}.subject"),
      href: ->(chosen) { routes.polymorphic_path([ :impact, :planning, topic.to_sym ], place: place, metric: chosen, plan_id: plan.id) }
    )
  end

  def chart
    parts = sources.map { |source| RetirementPlans::ProjectionChartComponent::Part.new(name: source.name, color: "var(--color-planning)", opacity: source.opacity, amounts: source.years) }
    RetirementPlans::ProjectionChartComponent.new(id: "module-plan-chart", simulation: path.simulation, markers: [], currency: plan.user.family.currency, measure: t("tax_strategies.metrics.#{metric}.name"),
                                                  parts: parts, amounts: moved)
  end

  def path_to(action = nil)
    helpers.polymorphic_path([ action, :planning, page.to_sym ].compact, plan_id: plan.id)
  end

  def short(amount)
    helpers.short_money(Money.new(amount, plan.user.family.currency))
  end
end
