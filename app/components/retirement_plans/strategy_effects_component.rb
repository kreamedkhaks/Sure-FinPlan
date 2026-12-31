# frozen_string_literal: true

# What a tax strategy changes over the whole plan, and which accounts pay with
# it and without. Formatting only: the figures come from two
# RetirementPlan::StrategyPaths.
class RetirementPlans::StrategyEffectsComponent < ViewComponent::Base
  Line = Data.define(:key, :name, :saved, :tried, :difference)
  FIGURES = %i[total_tax average_rate heirs_tax total_converted required surcharges subsidies penalties].freeze
  # Those with nothing to say are left out, but for the ones every plan has.
  ALWAYS = %i[total_tax average_rate].freeze

  attr_reader :saved_name

  # @param accounts [Hash] the accounts' names by id
  def initialize(path:, saved:, saved_name:, currency:, accounts:)
    @path = path
    @saved = saved
    @saved_name = saved_name
    @currency = currency
    @accounts = accounts
  end

  def figures
    FIGURES.filter_map do |figure|
      saved, tried = @saved.public_send(figure) || 0, @path.public_send(figure) || 0
      next if ALWAYS.exclude?(figure) && [ saved, tried ].all? { |amount| amount.round.zero? }

      # Rounded as shown, so the difference is that of the two rates on screen.
      saved, tried = saved.round(3), tried.round(3) if figure == :average_rate
      line(figure, t("retirement_plans.strategy_effects.lines.#{figure}"), saved, tried, format: figure == :average_rate ? :rate : :money)
    end
  end

  # What comes out of each account, then what is converted from it, the most
  # first.
  def accounts
    lines_of(:withdrawn) + lines_of(:converted)
  end

  # Nil for a strategy that holds no withdrawals back, or does in every year.
  def over_limit_text
    years = @path.years_over_limit
    return if years.empty?

    [ t("retirement_plans.strategy_effects.over_limit", count: years.size, years: spans_of(years)), t("retirement_plans.strategy_effects.over_limit_why") ].join(" ")
  end

  private
    def lines_of(kind)
      saved, tried = [ @saved, @path ].map { |path| by_name(path.public_send(kind)) }
      (tried.keys | saved.keys).reject { |account| [ saved, tried ].all? { |amounts| amounts[account].round.zero? } }
                               .sort_by { |account| [ -tried[account], -saved[account] ] }
                               .map { |account| line("#{kind}-#{account}", t("retirement_plans.strategy_effects.accounts.#{kind}", account: account), saved[account], tried[account]) }
    end

    # A Roth the strategy opens has no account of its own.
    def by_name(amounts)
      amounts.each_with_object(Hash.new(0)) { |(id, amount), sums| sums[@accounts[id] || t("retirement_plans.new_roth")] += amount }
    end

    # "2046 to 2061 and 2065"
    def spans_of(years)
      years.slice_when { |one, other| other != one + 1 }
           .map { |span| span.one? ? span.first.to_s : t("retirement_plans.strategy_effects.span", first: span.first, last: span.last) }.to_sentence
    end

    def line(key, name, saved, tried, format: :money)
      Line.new(key: key, name: name, saved: send(format, saved), tried: send(format, tried), difference: change(tried - saved, format))
    end

    # Signed, so more and less read apart without color.
    def change(amount, format)
      text = send(format, amount.abs)
      return text if text == send(format, 0)

      "#{amount.positive? ? "+" : "-"}#{text}"
    end

    def money(amount)
      Money.new(amount.round, @currency).format(precision: 0)
    end

    def rate(share)
      helpers.number_to_percentage(share * 100, precision: 1, strip_insignificant_zeros: true)
    end
end
