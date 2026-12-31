# frozen_string_literal: true

# A tax strategy's years as columns, with the plan it is compared with as
# dashes, one measure at a time. Formatting only: the figures come from two
# RetirementPlan::StrategyPaths. Another measure is a link, so the page puts
# this in a turbo frame.
class RetirementPlans::StrategyChartComponent < ViewComponent::Base
  MEASURES = %w[taxes estate net_worth].freeze

  attr_reader :name, :measure

  # @param saved_name [String] what the legend calls the other plan
  # @param measure [String, nil] one of MEASURES, else the first
  # @param href [Proc] called with a measure, the path that shows it
  # @param accounts [Hash] the names of the plan's accounts, by id
  def initialize(path:, saved:, name:, saved_name:, currency:, href:, accounts:, measure: nil)
    @path = path
    @saved = saved
    @name = name
    @saved_name = saved_name
    @currency = currency
    @href = href
    @accounts = accounts
    @measure = measure.presence_in(MEASURES) || MEASURES.first
  end

  def href(measure)
    @href.call(measure)
  end

  def label(measure)
    t("retirement_plans.strategy_chart.measures.#{measure}")
  end

  # Where the strategy's gain comes from, a sentence each.
  def reasons
    [ payback_text, heirs_text ].compact
  end

  def chart
    RetirementPlans::ProjectionChartComponent.new(
      id: "strategy-chart-#{measure}", simulation: @path.simulation, markers: [], currency: @currency, name: name, measure: label(measure),
      amounts: @path.public_send(measure), compared_amounts: @saved.public_send(measure), compared_name: @saved_name
    )
  end

  private
    def payback_text
      payback = @path.payback_against(@saved) or return

      t("retirement_plans.strategy_chart.payback", extra: money(payback.extra), age: payback.age, saved: money(payback.saved))
    end

    def heirs_text
      saving = @path.heirs_saving_against(@saved) or return

      t("retirement_plans.strategy_chart.heirs", amount: money(saving))
    end

    def money(amount)
      Money.new(amount.round, @currency).format(precision: 0)
    end
end
