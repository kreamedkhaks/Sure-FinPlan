# frozen_string_literal: true

# The best strategies found for a plan, against the plan as it is. Formatting
# only: the figures come from a RetirementPlan::OptimizerCache::Results.
class RetirementPlans::OptimizerComponent < ViewComponent::Base
  Row = Data.define(:key, :name, :details, :try)
  # The part of a gain from which it is said what else it comes from.
  IDLE_PART = 0.1

  attr_reader :plan, :results, :goal

  def initialize(plan:, results:, goal:)
    @plan = plan
    @results = results
    @goal = goal
  end

  def rows
    [
      Row.new(key: "current", name: t("retirement_plans.optimizer.current"), details: (describe(current) if current.strategy?), try: current),
      *(Row.new(key: "without", name: t("retirement_plans.optimizer.no_strategy"), details: nil, try: results.without) if results.without),
      *better.each_with_index.map { |try, place| Row.new(key: "best-#{place + 1}", name: describe(try), details: details_of(try), try: try) }
    ]
  end

  # What the best one adds to the goal, in words, or that nothing beats the plan.
  def headline
    best = better.first
    return t("retirement_plans.optimizer.nothing_better") if best.nil?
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
    row.key != "current"
  end

  def money(amount)
    Money.new(amount.round, plan.user.family.currency).format(precision: 0)
  end

  private
    def current
      results.current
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
      settings = try.settings
      parts = []
      parts << t("retirement_plans.optimizer.until_age", age: settings["conversions_until_age"]) if settings["conversions_until_age"]
      parts << t("retirement_plans.optimizer.yearly_cap", amount: money(settings["conversions_yearly_cap"])) if settings["conversions_yearly_cap"]
      parts << t("retirement_plans.optimizer.gains_limit") if settings["strategy_gains_limit"]
      parts << t("retirement_plans.optimizer.subsidy_limit", limit: settings["strategy_subsidy_limit"]) if settings["strategy_subsidy_limit"]
      parts << t("retirement_plans.optimizer.surcharge_tiers.#{settings["strategy_surcharge_tier"]}") if settings["strategy_surcharge_tier"]
      parts << order_of(settings["withdrawal_order"]) if settings["withdrawal_order"] != plan.withdrawal_order
      parts.join(". ").presence
    end

    # The types the plan has, first to last.
    def order_of(order)
      return t("retirement_plans.optimizer.usual_order") if order.empty?

      names = order.map(&:to_sym).select { |source| source.in?(held) }.map { |source| t("retirement_plans.withdrawal_order.sources.#{source}") }
      t("retirement_plans.optimizer.order", order: names.join(", "))
    end

    def held
      @held ||= plan.account_pool(as_of: Date.current).pool.pots.map(&:source) | [ :tax_free ]
    end
end
