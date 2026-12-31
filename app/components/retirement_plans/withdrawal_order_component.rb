# frozen_string_literal: true

# The types of money a plan draws on, in the order it does, each with the years
# it pays for. The rows can be moved, which saves the order.
class RetirementPlans::WithdrawalOrderComponent < ViewComponent::Base
  # Of a year's column in a row's chart.
  CHART_HEIGHT = 24
  ICONS = { cash: "banknote", crypto: "bitcoin", taxable: "chart-line", pretax: "landmark", health: "heart-pulse", roth_paid_in: "landmark", tax_free: "landmark" }.freeze

  # `accounts` are their names, and `drawn` what each year takes in today's
  # money, for the years that take any.
  Row = Data.define(:source, :accounts, :drawn) do
    def used? = drawn.any?
    def total = drawn.values.sum
  end

  attr_reader :plan, :projection

  # @param projection [RetirementPlan::AccountProjection, nil] nil for a plan
  #   that can't be worked out yet, which has an order all the same
  # @param accounts [Array<Account>] those that fund the plan
  def initialize(plan:, projection:, accounts:)
    @plan = plan
    @projection = projection
    @accounts = accounts
  end

  # One type of money leaves nothing to choose.
  def render?
    rows.many?
  end

  def rows
    @rows ||= plan.withdrawal_sources.filter_map do |source|
      names = names_by_source[source]
      Row.new(source: source, accounts: names, drawn: drawn_from(source)) if names
    end
  end

  def years
    @years ||= projection ? projection.rows.map(&:year) : []
  end

  def name_of(row)
    t("retirement_plans.withdrawal_order.sources.#{row.source}")
  end

  def usage(row)
    return t("retirement_plans.withdrawal_order.unused") unless row.used?

    first, last = row.drawn.keys.minmax.map { |year| year - projection.simulation.birth_year }
    t("retirement_plans.withdrawal_order.#{first == last ? "used_once" : "used"}", first: first, last: last, amount: money(row.total))
  end

  # In pixels, against the most any type gives in a year.
  def height(row, year)
    amount = row.drawn.fetch(year, 0)
    amount.zero? ? 0 : (amount.to_f / most * CHART_HEIGHT).ceil.clamp(1, CHART_HEIGHT)
  end

  private
    def names_by_source
      @names_by_source ||= @accounts.each_with_object({}) do |account, names|
        suggestion = RetirementPlan::AccountSuggestion.new(account)
        sources = suggestion.layered? ? [ :roth_paid_in, suggestion.source ] : [ suggestion.source ]
        sources.each { |source| (names[source] ||= []) << account.name }
      end.tap do |names|
        opened = projection && projection.pool.pots.any? { |pot| pot.id.start_with?(RetirementPlan::TaxStrategies::NEW_ROTH) }
        %i[roth_paid_in tax_free].each { |source| (names[source] ||= []) << I18n.t("retirement_plans.new_roth") } if opened
      end
    end

    def drawn_from(source)
      drawn_by_source.filter_map { |year, drawn| [ year, drawn[source] ] if drawn[source] }.to_h
    end

    def drawn_by_source
      @drawn_by_source ||= projection&.drawn_by_source || {}
    end

    def most
      @most ||= drawn_by_source.values.flat_map(&:values).max
    end

    def money(amount)
      Money.new(amount, plan.user.family.currency).format(precision: 0)
    end
end
