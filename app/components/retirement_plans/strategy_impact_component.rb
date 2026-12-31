# frozen_string_literal: true

# What a tax strategy changes about one thing: the difference in words, both
# figures, and each year as columns with the other plan as dashes. Formatting
# only: the figures come from two RetirementPlan::StrategyPaths. Another metric
# is a link, so this is a turbo frame of its own.
class RetirementPlans::StrategyImpactComponent < ViewComponent::Base
  # Differences smaller than these are rounding.
  NOTABLE = { money: 1, rate: 0.0005 }.freeze

  attr_reader :metric, :id, :name, :other_name

  # @param metric [String] one of RetirementPlan::StrategyPath::METRICS
  # @param path [RetirementPlan::StrategyPath] with the strategy
  # @param other [RetirementPlan::StrategyPath] what it is compared with
  # @param href [Proc] called with a metric, the path that shows it
  # @param id [String] of the frame
  # @param subject [String, nil] what changes it, to start the sentence with
  def initialize(metric:, path:, other:, currency:, href:, id:, name: nil, other_name: nil, subject: nil, chart: true)
    @metric = metric
    @path = path
    @other = other
    @currency = currency
    @href = href
    @id = id
    @name = name || I18n.t("retirement_plans.strategy_impact.with")
    @other_name = other_name || I18n.t("retirement_plans.strategy_impact.without")
    @subject = subject || I18n.t("retirement_plans.strategy_impact.subject")
    @chart = chart
  end

  def metrics
    RetirementPlan::StrategyPath::METRICS.keys
  end

  def href(metric)
    @href.call(metric)
  end

  def figure
    @path.figure(metric)
  end

  def other_figure
    @other.figure(metric)
  end

  def change
    figure - other_figure
  end

  def changed?
    change.abs >= NOTABLE.fetch(rate? ? :rate : :money)
  end

  # Whether the change is what most people would want; nil where that depends.
  def better?
    wanted = RetirementPlan::StrategyPath::METRICS.fetch(metric).wanted
    wanted && change.positive? == (wanted == :more) if changed?
  end

  def tone
    { true => "text-success", false => "text-destructive", nil => "text-primary" }.fetch(better?)
  end

  def tone_icon
    { true => "thumbs-up", false => "thumbs-down", nil => "equal" }.fetch(changed? ? better? : nil)
  end

  def direction
    return "same" unless changed?

    change.positive? ? "more" : "less"
  end

  def sentence
    t("retirement_plans.strategy_impact.sentences.#{metric}.#{direction}", subject: @subject, amount: exact(change.abs))
  end

  # By how much, against the other; nil where that has nothing to go by.
  def share
    return if rate? || !changed? || other_figure.abs < 1

    number = helpers.number_to_percentage(change / other_figure.abs * 100, precision: 1)
    change.positive? ? "+#{number}" : number
  end

  def short(amount)
    rate? ? helpers.plan_percentage(amount) : helpers.short_money(money(amount))
  end

  def exact(amount)
    rate? ? helpers.plan_percentage(amount) : money(amount.round).format(precision: 0)
  end

  def chart
    return unless @chart

    RetirementPlans::ProjectionChartComponent.new(
      id: "#{id}-chart", simulation: @path.simulation, markers: [], currency: @currency, name: name, measure: t("tax_strategies.metrics.#{metric}.name"),
      amounts: @path.by_year(metric), compared_amounts: @other.by_year(metric), compared_name: other_name, percent: rate?
    )
  end

  private
    def rate?
      RetirementPlan::StrategyPath::METRICS.fetch(metric).kind == :rate
    end

    def money(amount)
      Money.new(amount, @currency)
    end
end
