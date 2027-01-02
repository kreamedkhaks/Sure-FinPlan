# frozen_string_literal: true

# The portfolio at each year end, in today's money: a column a year, with the
# plan's markers standing on the years they fall in. Columns are paler once
# retired.
#
# Drawn as HTML, so it is there before any script runs and follows the theme;
# the `projection-chart` controller adds only the figures under the pointer.
# Heights are pixels worked out here, against a plot of a given height.
#
# A year can also carry the range its simulated markets fall in, shaded, and
# another plan's portfolio, as a dash. The axis makes room for both. Given its
# parts, a column is them stacked, the first at the bottom. Given a `measure`
# too, the columns show what the parts add up to instead of the portfolio, or
# the `amounts` given for it.
class RetirementPlans::ProjectionChartComponent < ViewComponent::Base
  PLOT_HEIGHT = 256
  # Where the chart is what the page is about.
  LARGE_PLOT_HEIGHT = 400
  BADGE = 24
  BADGE_GAP = 6
  # The width of the plot on a narrow phone, where badges sit closest.
  NARROW_PLOT = 330
  MAX_AGE_LABELS = 17
  MAX_NARROW_AGE_LABELS = 6

  # Parts of one color are told apart by each being paler than the one before.
  FADE = 0.2
  PALEST = 0.3

  attr_reader :simulation, :currency, :id, :compared_name, :plot_height, :parts, :measure

  Badge = Data.define(:marker, :left, :bottom)

  # A part of every column: `color` is a CSS color, and `amounts` its amount in
  # today's money by year.
  Part = Data.define(:name, :color, :opacity, :amounts, :id) do
    def initialize(name:, color:, opacity:, amounts:, id: nil)
      super
    end
  end

  # The opacity of the nth part of one color, from 0.
  def self.fade(index)
    [ 1 - index * FADE, PALEST ].max.round(2)
  end

  # @param range [Hash, nil] `low:` and `high:`, each with an amount a year in
  #   today's money (RetirementPlan::MonteCarloCache.range)
  # @param compared [RetirementPlan::Simulation, nil] the plan drawn as dashes
  # @param compared_amounts [Hash, nil] the measure's amount by year in the
  #   plan drawn as dashes, where the columns show one
  # @param compared_name [String, nil] what the legend calls it
  # @param parts [Array<Part>] what the columns are made up of
  # @param measure [String, nil] what the parts add up to, where that isn't the
  #   portfolio, such as "Income"
  # @param amounts [Hash, nil] the measure's amount by year, in today's money
  # @param breakdown [Hash] by year, the [ label, amount ] pairs its tooltip lists
  # @param plot_height [Integer] in pixels
  # @param name [String, nil] what the legend calls the plan the columns show
  # @param adjustable [Boolean] make retirement a handle to drag along the
  #   years, for the `plan-inputs` controller around the chart
  # @param months_path [Proc, nil] called with a year, the path to its months,
  #   which choosing its column then opens
  # @param percent [Boolean] whether the measure is a share, such as 0.12
  def initialize(simulation:, markers:, currency:, id:, range: nil, compared: nil, compared_amounts: nil, compared_name: nil, name: nil, parts: [], measure: nil, amounts: nil, breakdown: {}, plot_height: PLOT_HEIGHT, adjustable: false, months_path: nil, percent: false)
    @simulation = simulation
    @markers = markers
    @currency = currency
    @id = id
    @range = range
    @compared = compared
    @compared_amounts = compared_amounts
    @compared_name = compared_name
    @name = name
    @parts = parts
    @measure = measure
    @amounts = amounts
    @breakdown = breakdown
    @plot_height = plot_height
    @adjustable = adjustable
    @months_path = months_path
    @percent = percent
  end

  def adjustable?
    @adjustable
  end

  def months?
    @months_path.present?
  end

  def months_path(row)
    @months_path&.call(row.year)
  end

  # A picture hides what is in it from assistive tech, so with a handle in the
  # chart only the columns are one.
  def picture
    { role: "img", aria: { label: summary } }
  end

  def handle?(badge)
    adjustable? && badge.marker.kind == :retirement
  end

  # Whether the handle's name fits above it, clear of the other badges.
  def named?(badge)
    badges.none? { |other| other.bottom > badge.bottom && (other.left - badge.left).abs * NARROW_PLOT / 100 < BADGE * 2.5 }
  end

  def handle_attributes(badge)
    marker = badge.marker
    { role: "slider", tabindex: 0,
      aria: { label: t("retirement_plans.inputs.fields.retirement_age"), valuemin: rows.first.age, valuemax: rows.last.age, valuenow: marker.age,
              valuetext: t("retirement_plans.planner.milestones.in_year", year: marker.year, age: marker.age) },
      data: { plan_inputs_target: "handle", action: "pointerdown->plan-inputs#grab keydown->plan-inputs#nudge" } }
  end

  def name
    @name || t("retirement_plans.planner.legend.expected")
  end

  # The parts with anything in them that year, the first at the bottom.
  def parts_in(row)
    parts.select { |part| part.amounts.fetch(row.year).positive? }
  end

  def range?
    @range.present?
  end

  def compared?
    @compared.present? || @compared_amounts.present?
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
    return @compared_amounts[row.year] if @compared_amounts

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
    [ headline(row), 0 ].max
  end

  # The figure a year's tooltip leads with, which can be below zero.
  def headline(row)
    return row.end_value_real unless measure

    @amounts ? @amounts.fetch(row.year) : parts_in(row).sum(BigDecimal("0")) { |part| part.amounts.fetch(row.year) }
  end

  def headline_label
    measure || t("retirement_plans.planner.columns.end_value_real")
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
    [ (badges.map(&:bottom).max || 0) + BADGE + (adjustable? ? BADGE : 0) - plot_height, 0 ].max.ceil + 4
  end

  def summary
    highest = rows.max_by { |row| value(row) }
    t(measure ? "retirement_plans.planner.measure_summary" : "retirement_plans.planner.chart_summary", measure: measure,
      from: short(value(rows.first)), from_age: rows.first.age,
      peak: short(value(highest)), peak_age: highest.age,
      to: short(value(rows.last)), to_age: rows.last.age)
  end

  # An amount on the axis, and in full.
  def short(amount)
    @percent ? helpers.plan_percentage(amount) : helpers.short_money(money(amount))
  end

  def exact(amount)
    @percent ? helpers.plan_percentage(amount) : money(amount).format(precision: 0)
  end

  def money(amount)
    Money.new(amount, currency)
  end

  # What a year's tooltip lists under its headline, by label. Parts have their own.
  def tooltip_figures(row)
    return @breakdown.fetch(row.year, []) if measure
    return [] if parts.any?

    { end_value: row.end_value, contribution: row.contribution, withdrawal: row.withdrawal, growth: row.growth }
      .map { |column, amount| [ t("retirement_plans.planner.columns.#{column}"), amount ] }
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
