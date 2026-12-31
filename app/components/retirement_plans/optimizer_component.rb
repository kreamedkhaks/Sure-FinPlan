# frozen_string_literal: true

# The best strategies found for a plan, against the plan as it is: for a What If,
# against the strategy of the plan it is of, with the one it tries marked.
# Formatting only: the figures come from a RetirementPlan::OptimizerCache::Results.
class RetirementPlans::OptimizerComponent < ViewComponent::Base
  Row = Data.define(:key, :name, :details, :try)
  # The part of a gain from which it is said what else it comes from.
  IDLE_PART = 0.1

  attr_reader :plan, :results, :goal

  # @param trying [RetirementPlan::Optimizer::Try, nil] what an open What If tries
  # @param optimizer [RetirementPlan::Optimizer, nil] what the chart's years come from
  # @param strategy [String, nil] the key of the row to chart
  # @param measure [String, nil] what to chart of it
  def initialize(plan:, results:, goal:, trying: nil, optimizer: nil, strategy: nil, measure: nil)
    @plan = plan
    @results = results
    @goal = goal
    @trying = trying
    @optimizer = optimizer
    @strategy = strategy
    @measure = measure
  end

  def rows
    @rows ||= [
      Row.new(key: "current", name: saved_name, details: (describe(current) if current.strategy? || plan.what_if?), try: current),
      *(Row.new(key: "without", name: t("retirement_plans.optimizer.no_strategy"), details: nil, try: results.without) if results.without),
      *(Row.new(key: "trying", name: describe(@trying), details: details_of(@trying), try: @trying) if @trying && [ *results.without, *better ].none? { |try| tried?(try) }),
      *better.each_with_index.map { |try, place| Row.new(key: "best-#{place + 1}", name: describe(try), details: details_of(try), try: try) }
    ]
  end

  # What the best one adds to the goal, in words, or that nothing beats the plan.
  def headline
    best = better.first
    return nothing_better if best.nil?
    # One that covers more of the plan's spending ranks first even with less of
    # what the goal goes by.
    return t("retirement_plans.optimizer.found") unless gain_of(best).positive?

    t("retirement_plans.optimizer.better.#{goal}", amount: money(gain_of(best)))
  end

  def figures
    current.health ? %i[net_estate taxes health net_worth] : %i[net_estate taxes net_worth]
  end

  # How much of the best one's gain comes from money that sits idle in the plan
  # as it is, when that is a good part of it.
  def idle_note
    best, idle = better.first, results.idle
    return if best.nil? || idle.nil? || !gain_of(best).positive?

    part = gain_of(best) - idle.gain
    return if part < gain_of(best) * IDLE_PART

    from = { held_in: name_of(idle.held_in), rate: helpers.plan_percentage(idle.growth_rate), invested_in: name_of(idle.invested_in) }
    return t("retirement_plans.optimizer.idle_all", **from) unless idle.gain.round.positive?

    t("retirement_plans.optimizer.idle", part: money(part), gain: money(idle.gain), **from)
  end

  def usable?(row)
    row.key != "current" && !trying?(row)
  end

  def trying?(row)
    row.key != "current" && tried?(row.try)
  end

  # The strategies that can be charted against the plan.
  def charted
    rows.drop(1)
  end

  # The one asked for, else the one being tried, else the best.
  def chosen
    @chosen ||= charted.find { |row| row.key == @strategy } || charted.find { |row| trying?(row) } || charted.find { |row| row.key == "best-1" } || charted.first
  end

  def chart
    return if @optimizer.nil? || chosen.nil?

    path, saved = @optimizer.path_of(chosen.try), @optimizer.path_of(current)
    RetirementPlans::StrategyChartComponent.new(path: path, saved: saved, name: chosen.name, saved_name: saved_name, currency: plan.user.family.currency, measure: @measure, accounts: helpers.plan_account_names(plan),
                                                href: ->(measure) { results_planning_optimization_path(goal: goal, plan_id: plan.id, strategy: chosen.key, measure: measure) })
  end

  def measure
    @measure
  end

  def option_name(row)
    [ row.name, row.details ].compact.join(". ")
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  private
    def current
      results.current
    end

    def saved_name
      plan.what_if? ? t("retirement_plans.optimizer.saved", name: helpers.plan_name(plan.baseline)) : t("retirement_plans.optimizer.current")
    end

    def nothing_better
      plan.what_if? ? t("retirement_plans.optimizer.nothing_better_saved", name: helpers.plan_name(plan.baseline)) : t("retirement_plans.optimizer.nothing_better")
    end

    def tried?(try)
      @trying.present? && try.settings == @trying.settings
    end

    # Only what serves the goal better than the plan does by more than rounding.
    def better
      @better ||= results.best.select do |try|
        next try.lasts if try.lasts != current.lasts

        gain_of(try) > 100
      end
    end

    def gain_of(try)
      (figure(try) - figure(current)) * direction
    end

    def name_of(account_id)
      plan.user.family.accounts.find(account_id).name
    end

    def figure(try)
      try.public_send(RetirementPlan::Optimizer::GOALS.fetch(goal).first)
    end

    def direction
      RetirementPlan::Optimizer::GOALS.fetch(goal).last
    end

    def describe(try)
      helpers.tax_strategy_name(try.settings)
    end

    def details_of(try)
      helpers.tax_strategy_details(try.settings, plan: plan, usual_order: current.settings["withdrawal_order"])
    end
end
