# frozen_string_literal: true

# The portfolio at each year end, in today's money: a column a year, with the
# plan's markers standing on the years they fall in. Columns are paler once
# retired, and the years after the money runs out are hatched.
#
# Drawn as HTML, so it is there before any script runs and follows the theme;
# the `projection-chart` controller adds only the figures under the pointer.
# Heights are pixels worked out here, against a plot of a given height.
#
# A year can also carry the range its simulated markets fall in, shaded, and
# another plan's portfolio, as a dash. The axis makes room for both.
class RetirementPlans::ProjectionChartComponent < ViewComponent::Base
  PLOT_HEIGHT = 256
  BADGE = 24
  BADGE_GAP = 6
  # The width of the plot on a narrow phone, where badges sit closest.
  NARROW_PLOT = 330
  MAX_AGE_LABELS = 17
  MAX_NARROW_AGE_LABELS = 6
  # Fewer years than this share of the plan leave no room for the words.
  WARNING_LABEL_SHARE = 0.2

  attr_reader :simulation, :currency, :id, :compared_name, :plot_height

  Badge = Data.define(:marker, :left, :bottom)

  # @param range [Hash, nil] `low:` and `high:`, each with an amount a year in
  #   today's money (RetirementPlan::MonteCarloCache.range)
  # @param compared [RetirementPlan::Simulation, nil] the plan drawn as dashes
  # @param compared_name [String, nil] what the legend calls it
  # @param plot_height [Integer] in pixels
  # @param name [String, nil] what the legend calls the plan the columns show
  def initialize(simulation:, markers:, currency:, id:, range: nil, compared: nil, compared_name: nil, name: nil, plot_height: PLOT_HEIGHT)
    @simulation = simulation
    @markers = markers
    @currency = currency
    @id = id
    @range = range
    @compared = compared
    @compared_name = compared_name
    @name = name
    @plot_height = plot_height
  end

  def name
    @name || t("retirement_plans.planner.legend.expected")
  end

  def range?
    @range.present?
  end

  def compared?
    @compared.present?
  end

  # The year's [low, high]; nil without a range.
  def range_in(row)
    return unless range?

    index = row.year - simulation.first_year
    [ @range[:low][index].to_d, @range[:high][index].to_d ]
  end

  # The other plan's portfolio that year; nil in a year it does not reach.
  def compared_in(row)
    return unless compared?

    @compared_values ||= @compared.rows.to_h { |other| [ other.year, value(other) ] }
    @compared_values[row.year]
  end

  def render?
    rows.size >= 2
  end

  def rows
    simulation.rows
  end

  def value(row)
    [ row.end_value_real, 0 ].max
  end

  def height(row)
    pixels = (value(row) / axis_top * plot_height).to_f.round(1)
    value(row).positive? ? [ pixels, 1 ].max : 0
  end

  def ticks
    @ticks ||= (0..(peak / tick_step).ceil).map { |n| n * tick_step }
  end

  # Where an amount sits on the axis, in pixels.
  def bottom_of(amount)
    (amount / axis_top * plot_height).to_f.round(1)
  end

  # Ages under the columns, as many as fit; the narrow set is a subset, so a
  # phone hides the others.
  def age_labels
    rows.each_with_index.select { |_, i| (i % label_step).zero? }.map do |row, i|
      { age: row.age, left: center(i), narrow: (i % narrow_label_step).zero? }
    end
  end

  # Each badge above its year's column, lifted clear of any it would cover.
  def badges
    @badges ||= dated_markers.each_with_object([]) do |marker, placed|
      index = index_of(marker)
      bottom = height(rows[index]) + BADGE_GAP
      placed.select { |badge| beside?(index_of(badge.marker), index) }.sort_by(&:bottom).each do |badge|
        bottom = badge.bottom + BADGE + 2 if (badge.bottom - bottom).abs < BADGE + 2
      end
      placed << Badge.new(marker: marker, left: center(index), bottom: bottom)
    end
  end

  # Room above the plot for the badges that stand higher than its top.
  def headroom
    [ (badges.map(&:bottom).max || 0) + BADGE - plot_height, 0 ].max.ceil + 4
  end

  def depletion_left
    percent(simulation.depletion_year - simulation.first_year) if simulation.depletion_year
  end

  def warning_label?
    depletion_left && 100 - depletion_left >= WARNING_LABEL_SHARE * 100
  end

  def summary
    highest = rows.max_by { |row| value(row) }
    t("retirement_plans.planner.chart_summary",
      from: helpers.short_money(money(value(rows.first))), from_age: rows.first.age,
      peak: helpers.short_money(money(value(highest))), peak_age: highest.age,
      to: helpers.short_money(money(value(rows.last))), to_age: rows.last.age)
  end

  def money(amount)
    Money.new(amount, currency)
  end

  def tooltip_figures(row)
    { end_value: row.end_value, contribution: row.contribution, withdrawal: row.withdrawal, growth: row.growth }
  end

  def hatching
    "repeating-linear-gradient(-45deg, color-mix(in oklab, var(--color-warning) 16%, transparent) 0 4px, transparent 4px 10px)"
  end

  private
    def dated_markers
      @markers.select { |marker| marker.on_chart && marker.year&.between?(simulation.first_year, simulation.last_year) }.sort_by(&:year)
    end

    def index_of(marker)
      marker.year - simulation.first_year
    end

    def beside?(one, other)
      (one - other).abs * NARROW_PLOT / rows.size < BADGE + 2
    end

    def percent(years)
      (years * 100.0 / rows.size).round(3)
    end

    def center(index)
      percent(index + 0.5)
    end

    def peak
      @peak ||= rows.flat_map { |row| [ value(row), range_in(row)&.last, compared_in(row) ] }.compact.max
    end

    def axis_top
      ticks.last.positive? ? ticks.last : tick_step
    end

    # The smallest round step that keeps the axis to five lines above zero.
    def tick_step
      @tick_step ||= if peak.zero?
        BigDecimal(1)
      else
        rough = peak / 5
        magnitude = BigDecimal(10)**Math.log10(rough).floor
        [ 1, 2, 5, 10 ].map { |n| n * magnitude }.find { |step| step >= rough }
      end
    end

    def label_step
      (rows.size / MAX_AGE_LABELS.to_f).ceil
    end

    def narrow_label_step
      label_step * (rows.size / label_step / MAX_NARROW_AGE_LABELS.to_f).ceil
    end
end
