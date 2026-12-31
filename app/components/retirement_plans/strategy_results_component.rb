# frozen_string_literal: true

# What a search for the best tax strategy found, against the plan without one.
# Formatting only: the figures come from a RetirementPlan::OptimizerCache::Results.
class RetirementPlans::StrategyResultsComponent < ViewComponent::Base
  Row = Data.define(:place, :name, :chips, :try)
  # What a goal goes by, as RetirementPlan::StrategyPath::METRICS names it.
  GOAL_METRICS = { "estate" => "net_legacy", "taxes" => "taxes", "net_worth" => "net_worth", "rate" => "effective_rate", "required" => "required",
                   "surcharges" => "surcharges", "health" => "surcharges" }.freeze
  # The part of a gain from which it is said what else it comes from.
  IDLE_PART = 0.1

  attr_reader :plan, :results, :goal

  # @param optimizer [RetirementPlan::Optimizer] of the same search, for the years of the best one
  # @param metric [String, nil] what to chart of it, else what the goal goes by
  def initialize(plan:, results:, optimizer:, goal:, depth:, metric: nil)
    @plan = plan
    @results = results
    @optimizer = optimizer
    @goal = goal
    @depth = depth
    @metric = metric
  end

  def rows
    @rows ||= results.best.each_with_index.map do |try, index|
      Row.new(place: index + 1, name: helpers.tax_strategy_name(try.settings),
              chips: helpers.strategy_chips(try.settings, plan: plan, usual_order: results.without.settings["withdrawal_order"]), try: try)
    end
  end

  def winner
    rows.first
  end

  # What a strategy adds to the goal, or takes off it, as a figure: nil for one
  # that is better only because it lasts.
  def gain(row)
    gained = @optimizer.gain_of(row.try, against: results.without)
    rate? ? helpers.plan_percentage(gained) : money(gained) if gained.positive?
  end

  def headline
    gain(winner) ? t("retirement_plans.strategy_results.gained.#{goal}") : t("retirement_plans.strategy_results.lasts")
  end

  # The goal's own figure first.
  def figures(row)
    try = row.try
    { "net_legacy" => money(try.net_estate), "taxes" => money(try.taxes), "penalties" => (money(try.penalties) if try.penalties.round.positive?),
      "effective_rate" => helpers.plan_percentage(try.effective_rate), "net_worth" => money(try.net_worth),
      "required" => money(try.required), "surcharges" => (money(try.surcharges) if plan.health_coverage?(:medicare)) }.compact.sort_by { |metric, _| metric == GOAL_METRICS.fetch(goal) ? 0 : 1 }
  end

  # Whether the plan has this one already.
  def used?(row)
    plan.tax_strategy? && row.try.settings == RetirementPlan::TaxStrategies::BLANK.merge(plan.strategy_settings)
  end

  def path
    @path ||= @optimizer.path_of(winner.try)
  end

  def impact
    RetirementPlans::StrategyImpactComponent.new(
      metric: @metric || GOAL_METRICS.fetch(goal), path: path, other: without, currency: plan.user.family.currency, id: "strategy-winner-impact",
      href: ->(one) { helpers.results_planning_tax_strategy_path(goal: goal, depth: @depth, plan_id: plan.id, metric: one) }
    )
  end

  # Where the gain comes from, a sentence each.
  def reasons
    payback, heirs = path.payback_against(without), path.heirs_saving_against(without)
    [
      (t("retirement_plans.strategy_chart.payback", extra: money(payback.extra), age: payback.age, saved: money(payback.saved)) if payback),
      (t("retirement_plans.strategy_chart.heirs", amount: money(heirs)) if heirs), idle_note
    ].compact
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  private
    def rate?
      goal == "rate"
    end

    def without
      @without ||= @optimizer.path_of(results.without)
    end

    # How much of the gain comes from money that sits idle in the plan as it is,
    # when that is a good part of it.
    def idle_note
      idle, gained = results.idle, @optimizer.gain_of(winner.try, against: results.without)
      return if idle.nil? || !gained.positive? || gained - idle.gain < gained * IDLE_PART

      from = { held_in: name_of(idle.held_in), rate: helpers.plan_percentage(idle.growth_rate), invested_in: name_of(idle.invested_in) }
      return t("retirement_plans.strategy_results.idle_all", **from) unless idle.gain.round.positive?

      t("retirement_plans.strategy_results.idle", part: money(gained - idle.gain), gain: money(idle.gain), **from)
    end

    def name_of(account_id)
      plan.user.family.accounts.find(account_id).name
    end
end
