# frozen_string_literal: true

# A plan's income or its spending: each line in its group, and what they come to
# in every year. Formatting only: the figures come from a
# RetirementPlan::LineYears.
class RetirementPlans::LinesSectionComponent < ViewComponent::Base
  COLORS = {
    work: "var(--color-green-600)", benefits: "var(--color-blue-500)", other: "var(--color-indigo-500)",
    living: "var(--color-yellow-500)", home: "var(--color-cyan-500)", loans: "var(--color-violet-500)", one_time: "var(--color-pink-500)"
  }.freeze
  INCOME_ICONS = { "salary" => "briefcase", "bonus" => "gift", "side_work" => "wallet", "pension" => "landmark", "social_security" => "landmark", "other" => "banknote" }.freeze
  ICONS = { living: "shopping-bag", home: "house", loans: "hand-coins", one_time: "calendar-clock" }.freeze
  # Groups offered before they have a line.
  ALWAYS = { income: %i[work benefits one_time], spending: %i[living one_time] }.freeze

  # How far the other lines step back while one is being changed.
  BEHIND = 0.4

  attr_reader :side, :plan, :outlook, :currency

  def self.color_of(stream)
    COLORS.fetch(RetirementPlan::LineYears.group_of(stream))
  end

  def self.icon_of(stream)
    INCOME_ICONS.fetch(stream.income_type, ICONS.fetch(RetirementPlan::LineYears.group_of(stream), "banknote"))
  end

  # Given a block, that takes the list's place: the line being changed.
  #
  # @param side [Symbol] :income or :spending
  # @param editing [RetirementPlan::Stream, nil] the line being changed
  # @param saved [RetirementPlan::Outlook, nil] the plan as it was saved, drawn
  #   as dashes, where `outlook` has changes that aren't
  # @param preview [Boolean] only what the lines come to, for its Turbo frame
  # @param errors [Array<String>] why the changes can't be drawn
  # @param texts [Hash] what the panel's rows now say, by step
  def initialize(side:, plan:, outlook:, currency:, cards: false, editing: nil, saved: nil, preview: false, errors: [], texts: {})
    @side = side
    @plan = plan
    @outlook = outlook
    @currency = currency
    @cards = cards
    @editing = editing
    @saved = saved
    @preview = preview
    @errors = errors
    @texts = texts
  end

  def cards?
    @cards
  end

  def groups
    RetirementPlan::LineYears::GROUPS.fetch(side).filter_map do |key|
      lines = grouped.fetch(key, [])
      next if lines.empty? && !key.in?(ALWAYS.fetch(side))

      RetirementPlans::SectionComponent::Group.new(
        key: key, name: t("planning.sections.groups.#{key}"), color: COLORS.fetch(key), total: total_of(lines), weight: weight_of(lines),
        items: lines.map { |stream| item(stream) }, add: add_to(key)
      )
    end
  end

  def outlook_options
    { figures: figures, chart_title: text("chart"), chart_hint: t("planning.sections.chart_hint"), errors: @errors, texts: @texts }
  end

  def figures
    before = totals_of(saved_years)
    totals_of(years).map do |key, total|
      was = before[key]
      hint = t("planning.sections.was", amount: was) if was && was != total
      RetirementPlans::SectionComponent::Figure.new(label: text(key), value: total, hint: hint)
    end
  end

  def chart?
    years.present? && years.total.positive? && simulation.rows.size >= 2
  end

  def chart
    RetirementPlans::ProjectionChartComponent.new(id: "plan-#{side}-chart", simulation: simulation, markers: markers, currency: currency, parts: parts, measure: text("measure"),
                                                  compared_amounts: saved_amounts, compared_name: t("planning.sections.saved_plan"))
  end

  def href
    side == :income ? helpers.planning_income_path : helpers.planning_expenses_path
  end

  # Homes whose running costs the plan leaves out.
  def homes_without_costs
    side == :spending ? plan.homes_without_costs : []
  end

  def text(key)
    t("planning.sections.#{side}.#{key}")
  end

  private
    def simulation
      outlook.simulation
    end

    def streams
      @streams ||= streams_of(outlook.plan)
    end

    def streams_of(plan)
      plan.streams.select { |stream| stream.taxed? == (side == :income) }.sort_by { |stream| [ stream.start_year || 0, stream.name ] }
    end

    def grouped
      @grouped ||= RetirementPlan::LineYears.grouped(streams, side: side).to_h
    end

    def years
      @years ||= (RetirementPlan::LineYears.new(streams, simulation: simulation) if simulation)
    end

    def saved_years
      return if @saved&.simulation.nil?

      @saved_years ||= RetirementPlan::LineYears.new(streams_of(@saved.plan), simulation: @saved.simulation)
    end

    # What the saved plan comes to each year; nil without changes to it.
    def saved_amounts
      saved_years && simulation.rows.to_h { |row| [ row.year, row.year <= @saved.simulation.last_year ? saved_years.total_in(row.year) : nil ] }
    end

    # Each figure as it is shown.
    def totals_of(years)
      return {} if years.nil?

      { "this_year" => years.total_in(years.simulation.first_year), "retired_year" => years.average_retired_year, "whole_plan" => years.total }
        .compact.transform_values { |amount| money(amount) }
    end

    def moments
      @moments ||= simulation&.moments || plan.milestone_moments(as_of: outlook.as_of)
    end

    def markers
      RetirementPlans::Marker.all(simulation: simulation, milestones: [], fi_number: nil, own: plan.custom_milestones)
    end

    # This year's total, or when a group that is yet to start does.
    def total_of(lines)
      return if years.nil? || lines.empty?

      total = years.total_in(simulation.first_year, lines)
      return money(total) if total.positive?

      starts = years.first_paid_year(lines)
      t("planning.sections.from_year", year: starts) if starts
    end

    def weight_of(lines)
      return if years.nil? || lines.empty?

      whole = years.total_in(simulation.first_year)
      whole.positive? ? (years.total_in(simulation.first_year, lines) / whole * 100).round(1) : 0
    end

    def item(stream)
      RetirementPlans::SectionComponent::Item.new(
        id: stream.id, name: stream.name, icon: self.class.icon_of(stream),
        summary: helpers.render("retirement_plans/inputs/stream_summary", stream: stream, moments: moments),
        amount: Money.new(stream.amount, stream.currency).format(precision: 0),
        href: helpers.edit_retirement_plan_stream_path(stream, plan_id: plan.id), frame: frame
      )
    end

    # A line opens in place of the list, or on its step's page from another.
    def frame
      cards? ? :_top : RetirementPlans::SectionComponent::FRAME
    end

    def add_to(group)
      kind, type = case group
      when :work then %w[income salary]
      when :benefits then %w[income pension]
      when :other then %w[income other]
      when :living then %w[expense]
      when :one_time then [ side == :income ? "one_off_income" : "one_off" ]
      else return
      end
      RetirementPlans::SectionComponent::Link.new(text: t("planning.sections.add.#{group}"), href: helpers.new_retirement_plan_stream_path({ plan_id: plan.id, kind: kind, income_type: type }.compact), frame: frame)
    end

    def parts
      grouped.flat_map do |group, lines|
        lines.each_with_index.map do |stream, index|
          RetirementPlans::ProjectionChartComponent::Part.new(
            name: stream.name, color: COLORS.fetch(group), amounts: years.amounts_of(stream),
            opacity: opacity_of(stream, index)
          )
        end
      end
    end

    # The line being changed stands out from the rest.
    def opacity_of(stream, index)
      fade = RetirementPlans::ProjectionChartComponent.fade(index)
      return fade if @editing.nil?

      stream == @editing ? 1 : (fade * BEHIND).round(2)
    end

    def money(amount)
      helpers.short_money(Money.new(amount, currency))
    end
end
