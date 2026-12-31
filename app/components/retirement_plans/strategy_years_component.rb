# frozen_string_literal: true

# A plan's years as a part of its tax strategy sees them, one view at a time in a
# turbo frame of its own: what its tax is on, how that fills the brackets and at
# what rates, or what comes out of its accounts. Formatting only: the figures
# come from a RetirementPlan::StrategyPath or a RetirementPlan::AccountProjection.
class RetirementPlans::StrategyYearsComponent < ViewComponent::Base
  INCOME = %w[brackets income rates].freeze
  VIEWS = { "converts" => INCOME, "harvests" => INCOME, "shields" => %w[accounts types] }.freeze
  FRAME = "module-years"

  INCOME_COLORS = {
    "earned" => "var(--color-gray-500)", "social_security" => "var(--color-yellow-500)", "withdrawals" => "var(--color-blue-500)", "conversions" => "var(--color-planning)",
    "gains" => "var(--color-green-600)", "harvests" => "var(--color-fuchsia-500)", "interest" => "var(--color-cyan-500)"
  }.freeze
  SOURCE_COLORS = {
    cash: "var(--color-green-600)", crypto: "var(--color-yellow-500)", taxable: "var(--color-blue-500)", pretax: "var(--color-violet-500)", health: "var(--color-pink-500)",
    roth_paid_in: "var(--color-cyan-500)", tax_free: "var(--color-teal-500)"
  }.freeze
  BRACKET_COLORS = { income: "var(--color-planning)", gains: "var(--color-green-600)" }.freeze
  # The palest a bracket gets.
  LOWEST = 0.2

  attr_reader :page, :plan, :view

  # @param path [RetirementPlan::StrategyPath, nil] for the views of income
  # @param projection [RetirementPlan::AccountProjection, nil] for those of accounts
  # @param accounts [Hash] the accounts' names by id
  def initialize(plan:, page:, view: nil, path: nil, projection: nil, accounts: {})
    @plan = plan
    @page = page
    @view = view || views.first
    @path = path
    @projection = projection
    @accounts = accounts
  end

  def views
    VIEWS.fetch(Planning::StrategyModulesController::PAGES.fetch(page))
  end

  def render?
    simulation.present?
  end

  def path_to(view)
    helpers.polymorphic_path([ :years, :planning, page.to_sym ], view: view, plan_id: plan.id)
  end

  def chart
    options = { id: "module-years-chart", simulation: simulation, markers: [], currency: plan.user.family.currency, measure: text("measure") }
    return RetirementPlans::ProjectionChartComponent.new(**options, **rates) if view == "rates"

    RetirementPlans::ProjectionChartComponent.new(**options, parts: send("#{view}_parts"))
  end

  def text(key)
    t("retirement_plans.strategy_years.#{view}.#{key}")
  end

  private
    def simulation
      (@path || @projection)&.simulation
    end

    def rates
      { amounts: @path.by_year("effective_rate"), name: t("retirement_plans.strategy_years.rates.average"), compared_amounts: @path.next_rate, compared_name: t("retirement_plans.strategy_years.rates.next"), percent: true }
    end

    def income_parts
      @path.income_by_kind.map { |kind, amounts| part(t("retirement_plans.strategy_years.kinds.#{kind}"), INCOME_COLORS.fetch(kind), amounts) }
    end

    # The higher the rate, the darker.
    def brackets_parts
      bands = @path.income_by_bracket
      bands.map do |(kind, rate), amounts|
        rates = bands.keys.filter_map { |one, other| other if one == kind }
        opacity = rates.one? ? 1 : LOWEST + (1 - LOWEST) * rates.index(rate) / (rates.size - 1)
        part(t("retirement_plans.strategy_years.bands.#{kind}", rate: rate), BRACKET_COLORS.fetch(kind), amounts, opacity: opacity.round(2))
      end
    end

    def types_parts
      drawn = @projection.drawn_by_source
      plan.withdrawal_sources.filter_map do |source|
        amounts = drawn.transform_values { |types| types.fetch(source, 0) }
        part(t("retirement_plans.withdrawal_order.sources.#{source}"), SOURCE_COLORS.fetch(source), amounts) if amounts.values.any?(&:positive?)
      end
    end

    # Accounts of one type share its color.
    def accounts_parts
      @projection.pool.pots.group_by(&:source).sort_by { |source, _| plan.withdrawal_sources.index(source) }.flat_map do |source, pots|
        pots.map { |pot| [ pot, drawn_from(pot) ] }.select { |_, amounts| amounts.values.any?(&:positive?) }.each_with_index.map do |(pot, amounts), index|
          part(@accounts.fetch(pot.id) { t("retirement_plans.new_roth") }, SOURCE_COLORS.fetch(source), amounts, opacity: RetirementPlans::ProjectionChartComponent.fade(index))
        end
      end
    end

    def drawn_from(pot)
      @projection.rows.to_h { |row| [ row.year, row.accounts.withdrawals.fetch(pot.id, 0) / simulation.inflation_to_end_of(row.year) ] }
    end

    def part(name, color, amounts, opacity: 1)
      RetirementPlans::ProjectionChartComponent::Part.new(name: name, color: color, opacity: opacity, amounts: amounts)
    end
end
