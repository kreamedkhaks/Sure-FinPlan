# The panel of a plan's inputs beside its chart.
module PlanInputsHelper
  TABS = %w[main income spending growth taxes].freeze

  # How far each slider reaches. A larger number can still be typed, up to the
  # limit, and one already past either end stretches the scale to it.
  SETTING_SCALES = {
    retirement_age: { min: 40, max: 75, limit: 120, ticks: 5 },
    end_age: { min: 75, max: 105, limit: 120, ticks: 5 },
    safe_withdrawal_rate_percent: { min: 1, max: 8, step: 0.1, limit: 100, ticks: 1 },
    expected_annual_return_percent: { min: 0, max: 15, step: 0.1, limit: 100 },
    inflation_rate_percent: { min: 0, max: 10, step: 0.1, limit: 100 },
    retirement_growth_rate_percent: { min: 0, max: 15, step: 0.1, limit: 100 },
    savings_growth_rate_percent: { min: 0, max: 10, step: 0.1, limit: 100 },
    cash_growth_rate_percent: { min: 0, max: 5, step: 0.05, limit: 100 },
    crypto_growth_rate_percent: { min: 0, max: 25, step: 0.5, limit: 100 },
    property_growth_rate_percent: { min: 0, max: 10, step: 0.1, limit: 100 },
    return_volatility_percent: { min: 0, max: 30, step: 0.5, limit: 100 },
    success_target_percent: { min: 50, max: 100, step: 1, ticks: 10 },
    savings_rate_percent: { min: 0, max: 100, step: 1, ticks: 20 },
    pay_growth_rate_percent: { min: -5, max: 10, step: 0.1, limit: 20, ticks: 5 }
  }.freeze
  STREAM_SCALES = {
    growth_rate_percent: { min: -5, max: 10, step: 0.1, limit: 20, ticks: 5 },
    tax_rate_percent: { min: 0, max: 50, step: 0.5, limit: 99.99 },
    contribution_rate_percent: { min: 0, max: 25, step: 0.5, limit: 100 },
    match_rate_percent: { min: 0, max: 100, step: 5, limit: 999, ticks: 20 },
    match_up_to_percent: { min: 0, max: 15, step: 0.5, limit: 100, ticks: 3 }
  }.freeze
  # A year of a line's amount at the end of its scale.
  AMOUNT_SCALES = { "income" => 250_000, "expense" => 100_000, "one_off" => 200_000, "one_off_income" => 500_000 }.freeze

  # The tabs of the panel: tax brackets are only known for U.S. dollars.
  def plan_input_tabs
    Current.family.currency == "USD" ? TABS : TABS - %w[taxes]
  end

  # One of the plan's own settings as a slider. `place` tells apart one that is
  # on two tabs.
  def plan_setting_slider(plan, setting, estimate: nil, place: nil)
    value = plan.public_send(setting)
    plan_input_slider(name: "retirement_plan[#{setting}]", id: [ place, "retirement_plan", setting ].compact.join("_"),
                      label: t("retirement_plans.inputs.fields.#{setting}"), hint: t("retirement_plans.inputs.hints.#{setting}", default: "").presence,
                      value: value, estimate: estimate, scale: SETTING_SCALES.fetch(setting), unit: setting.end_with?("_percent") ? :percent : :number)
  end

  def plan_birth_year_slider(plan, as_of:)
    plan_input_slider(name: "retirement_plan[birth_year]", id: "retirement_plan_birth_year", label: t("retirement_plans.inputs.fields.birth_year"),
                      value: plan.birth_year, scale: { min: 1920, max: as_of.year.floor(-1), limit: as_of.year, ticks: 20 }, unit: :number)
  end

  # What a line of the plan comes to, as often as it is paid.
  def plan_amount_slider(stream, label: t("retirement_plans.inputs.fields.amount"), place: nil)
    paid = stream.one_off? ? t("retirement_plans.show.stream_kinds.#{stream.kind}") : t("retirement_plans.streams.form.amount_periods.#{stream.amount_period}")
    stream_slider(stream, :amount, label: label, place: place, hint: stream.taxed? ? t("retirement_plans.inputs.before_tax", paid: paid) : paid,
                                   scale: amount_scale(stream), unit: :money)
  end

  def plan_stream_percent_slider(stream, name)
    stream_slider(stream, name, label: t("retirement_plans.inputs.fields.stream.#{name}"), hint: t("retirement_plans.inputs.hints.stream.#{name}", default: "").presence,
                                scale: STREAM_SCALES.fetch(name), unit: :percent)
  end

  # The years the plan runs over.
  def plan_stream_year_slider(stream, name, as_of:)
    plan = stream.retirement_plan
    last = plan.birth_year ? [ plan.birth_year + plan.end_age, as_of.year + 1 ].max : as_of.year + 60
    stream_slider(stream, name, label: t("retirement_plans.inputs.fields.stream.#{name}"), scale: { min: as_of.year, max: last, limit: last + 50, edges: true }, unit: :number)
  end

  # The percentages of a line that are worth a slider: what it is not set up
  # with is under its details. A share of a home's value grows with the home.
  def plan_stream_percents(stream)
    [
      (:growth_rate_percent if stream.indexed && !stream.one_off? && !stream.follows_home?),
      (:tax_rate_percent if stream.taxed? && !stream.taxed_by_bracket?),
      (:contribution_rate_percent if stream.work?),
      *(%i[match_rate_percent match_up_to_percent] if stream.match_rate.positive?)
    ].compact
  end

  # A field with a way back to what is saved, which the browser shows once the
  # field differs from it. `names` when it takes several to undo.
  def plan_input(label:, saved:, name: nil, names: [ name ], **options, &block)
    tag.div(**options.merge(class: class_names("py-4 space-y-2", options[:class]))) do
      concat capture(&block)
      concat tag.button(t("retirement_plans.inputs.put_back", value: saved), type: "button", hidden: true, class: "text-sm text-link text-left focus-ring rounded-sm privacy-sensitive",
                        data: { plan_inputs_target: "putBack", names: names, label: label, action: "plan-inputs#putBack" })
    end
  end

  # Wording that follows the inputs, by the key of the element it goes in. Sent
  # again with every preview.
  def plan_input_texts(plan, outlook)
    moments = outlook.simulation&.moments || plan.milestone_moments(as_of: outlook.as_of)
    lines = plan.streams.flat_map do |stream|
      [ [ "stream-#{stream.id}", render("retirement_plans/inputs/stream_summary", stream: stream, moments: moments) ],
        [ "stream-#{stream.id}-amount", Money.new(paid_amount(stream), stream.currency).format(precision: 0) ] ]
    end

    {
      **lines.to_h,
      "living-costs" => t("retirement_plans.inputs.living_costs_total", amount: Money.new(monthly_living_costs(plan, outlook), Current.family.currency).format(precision: 0)),
      "less" => plan_text("less", born: plan.birth_year || t("retirement_plans.inputs.not_set"), rate: input_percentage(plan.safe_withdrawal_rate_percent)),
      "types" => growth_types_text(plan),
      "chance" => plan_text("chance", swing: input_percentage(plan.return_volatility_percent), target: input_percentage(plan.success_target_percent))
    }
  end

  # What each blank field counts as, by its name.
  def plan_input_estimates(plan, outlook)
    types = RetirementPlan::TypeGrowth::STORED.to_h { |type| [ "retirement_plan[#{type}_growth_rate_percent]", type_growth_estimate(plan, type) ] }
    derived = { "retirement_plan[savings_rate_percent]" => savings_rate_estimate(outlook) } unless plan.own_income?
    types.merge(derived || {}).compact.transform_values(&:to_f)
  end

  # A type left blank grows with the plan, and property with prices.
  def type_growth_estimate(plan, type)
    type == "property" ? plan.inflation_rate_percent : plan.expected_annual_return_percent
  end

  # What they save when no rate is given.
  def savings_rate_estimate(outlook)
    projection = outlook.projection
    return 0 unless projection.annual_income.positive?

    ((projection.annual_income - projection.annual_expenses) / projection.annual_income * 100).clamp(0, 100).round(1)
  end

  # Regular spending apart from loans.
  def plan_living_costs(plan)
    plan.streams.select { |stream| stream.kind == "expense" && !stream.repayment? }
  end

  # The figures over the chart, each with what the saved plan has for it when
  # that is something else.
  def plan_figures(outlook, saved: nil)
    before = saved&.simulation ? figure_texts(saved).values : []
    figure_texts(outlook).each_with_index.map { |(label, text), index| [ label, text, (before[index] if before[index] != text) ] }
  end

  private
    # One payment of a line, as a number: until a line is saved, its amount is
    # what was typed.
    def paid_amount(stream)
      stream.current_annual_amount / RetirementPlan::Stream::PERIODS_PER_YEAR.fetch(stream.amount_period)
    end

    def plan_input_slider(name:, id:, label:, value:, scale:, unit:, hint: nil, estimate: nil, currency: nil)
      min = [ scale[:min], value&.floor ].compact.min
      step = scale[:step] || 1
      every = scale[:ticks]
      ticks = [ min, scale[:max] ] if scale[:edges]
      ticks ||= (min..scale[:max]).step(every).to_a if every && ((scale[:max] - min) % every).zero? && (value || 0) <= scale[:max]
      ticks ||= Array.new(DS::SliderField::TICKS) { |index| index * scale[:max] / (DS::SliderField::TICKS - 1) } if unit == :money && value.to_d <= scale[:max]
      saved = value || estimate

      plan_input(name: name, label: label, saved: saved ? input_text(saved, unit, currency) : t("retirement_plans.inputs.not_set")) do
        render DS::SliderField.new(name: name, id: id, label: label, hint: hint, value: value, estimate: estimate, min: min, max: scale[:max], step: step,
                                   limit: scale[:limit] || scale[:max], ticks: ticks, unit: unit, currency: currency)
      end
    end

    def stream_slider(stream, name, label:, scale:, unit:, hint: nil, place: nil)
      plan_input_slider(name: "streams[#{stream.id}][#{name}]", id: [ place, "stream", stream.id, name ].compact.join("_"), label: label, hint: hint,
                        value: stream.public_send(name), scale: scale, unit: unit, currency: stream.currency)
    end

    # A round scale for one payment of the line, and steps of about a
    # hundredth of it. Never down to nothing, which is no line at all.
    def amount_scale(stream)
      factor = Money::Currency.new(stream.currency).default_precision.positive? ? 1 : 100
      most = AMOUNT_SCALES.fetch(stream.kind) * factor / RetirementPlan::Stream::PERIODS_PER_YEAR.fetch(stream.amount_period)
      max = most.ceil(-(most.to_s.length - 1))
      step = 10**(max.to_s.length - 3)
      { min: [ step, stream.amount.to_d ].min, max: max, step: step, limit: 1_000_000_000 }
    end

    def input_text(value, unit, currency)
      case unit
      when :money then Money.new(value, currency).format(precision: value.to_d.frac.zero? ? 0 : 2)
      when :percent then input_percentage(value)
      else value.to_s
      end
    end

    def input_percentage(value)
      number_to_percentage(value, precision: 2, strip_insignificant_zeros: true)
    end

    def plan_text(key, **values)
      t("retirement_plans.inputs.summaries.#{key}", **values)
    end

    def growth_types_text(plan)
      own = RetirementPlan::TypeGrowth::STORED.filter_map do |type|
        rate = plan.public_send(:"#{type}_growth_rate_percent")
        "#{t("retirement_plans.inputs.growth_types.#{type}")} #{input_percentage(rate)}" if rate
      end
      own.any? ? own.join(", ") : plan_text("types_same")
    end

    def monthly_living_costs(plan, outlook)
      plan.converted_streams(as_of: outlook.as_of).select { |line| line.kind == "expense" && !line.repayment }.sum(BigDecimal("0"), &:annual_amount) / 12
    end

    def figure_texts(outlook)
      money = ->(amount) { amount ? short_money(Money.new(amount, Current.family.currency)) : "–" }
      {
        t("retirement_plans.inputs.figures.at_retirement") => money.(outlook.savings_at_retirement),
        t("retirement_plans.inputs.figures.at_end", age: outlook.plan.end_age) => money.(outlook.savings_at_end),
        t("retirement_plans.inputs.figures.saving") => number_to_percentage(outlook.projection.effective_savings_rate * 100, precision: 0),
        t("retirement_plans.inputs.figures.independence") => money.(outlook.fi_number)
      }
    end
end
