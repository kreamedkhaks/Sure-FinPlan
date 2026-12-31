# frozen_string_literal: true

# The best strategies found for a plan, against the plan as it is. Formatting
# only: the figures come from a RetirementPlan::OptimizerCache::Results.
class RetirementPlans::OptimizerComponent < ViewComponent::Base
  Row = Data.define(:key, :name, :details, :try)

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
    return t("retirement_plans.optimizer.lasts") if best.lasts && !current.lasts

    t("retirement_plans.optimizer.better.#{goal}", amount: money((figure(best) - figure(current)).abs))
  end

  def figures
    %i[net_estate taxes net_worth]
  end

  def shortfall(try)
    t("retirement_plans.optimizer.runs_out", year: try.depletion_year) unless try.lasts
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

        (figure(try) - figure(current)) * direction > 100
      end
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
