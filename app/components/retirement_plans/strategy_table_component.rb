# frozen_string_literal: true

# The common tax strategies side by side on this plan, with the plan as it is
# and without one. The best of each column is marked. Formatting only: the
# figures come from RetirementPlan::Optimizer::Trys.
class RetirementPlans::StrategyTableComponent < ViewComponent::Base
  Row = Data.define(:key, :name, :details, :try)
  # Each column's figure of a Try, and whether more of it is better.
  COLUMNS = { "taxes" => [ :taxes, -1 ], "net_legacy" => [ :net_estate, 1 ], "effective_rate" => [ :effective_rate, -1 ], "net_worth" => [ :net_worth, 1 ],
              "required" => [ :required, -1 ], "surcharges" => [ :surcharges, -1 ] }.freeze

  attr_reader :plan

  # @param current [RetirementPlan::Optimizer::Try, nil] the plan's own strategy
  # @param common [Hash] a Try by its key in RetirementPlan::CommonStrategies
  def initialize(plan:, without:, common:, current: nil)
    @plan = plan
    @without = without
    @current = current
    @common = common
  end

  def rows
    @rows ||= [
      Row.new(key: "none", name: t("tax_strategies.none"), details: t("retirement_plans.strategy_table.none_hint"), try: @without),
      *(Row.new(key: "current", name: t("retirement_plans.strategy_table.current"), details: helpers.tax_strategy_name(@current.settings), try: @current) if @current),
      *@common.map { |key, try| Row.new(key: key, name: t("tax_strategies.common.#{key}.name"), details: t("tax_strategies.common.#{key}.hint"), try: try) }
    ]
  end

  # Medicare surcharges only where the plan has Medicare.
  def columns
    plan.health_coverage?(:medicare) ? COLUMNS.keys : COLUMNS.keys - [ "surcharges" ]
  end

  def best?(column, row)
    figure = figure(column, row)
    figure == best(column) && rows.any? { |other| figure(column, other) != figure }
  end

  def text(column, row)
    amount = figure(column, row)
    column == "effective_rate" ? helpers.number_to_percentage(amount * 100, precision: 1) : Money.new(amount, plan.user.family.currency).format(precision: 0)
  end

  private
    # As exact as it is shown, so that two that read the same are the same.
    def figure(column, row)
      row.try.public_send(COLUMNS.fetch(column).first).round(column == "effective_rate" ? 3 : 0)
    end

    # Of those whose money lasts as long as any's does.
    def best(column)
      (@best ||= {})[column] ||= begin
        lasting = rows.select { |row| row.try.lasts }.presence || rows
        lasting.map { |row| figure(column, row) }.public_send(COLUMNS.fetch(column).last.positive? ? :max : :min)
      end
    end
end
