module PlanSetupHelper
  # How far each slider reaches; a larger number can still be typed.
  SCALES = {
    tax_rate_percent: { max: 50, step: 0.5 }, salary: { max: 250_000, step: 1_000 }, contribution_percent: { max: 25, step: 1 },
    match_percent: { max: 25, step: 0.5 }, bonus: { max: 50_000, step: 500 }, pension: { max: 5_000, step: 50 },
    other_income: { max: 5_000, step: 50 }, social_security: { max: 5_000, step: 50 },
    inflation_percent: { max: 10, step: 0.1 }, brokerage_growth_percent: { max: 15, step: 0.1 }, retirement_growth_percent: { max: 15, step: 0.1 },
    savings_growth_percent: { max: 10, step: 0.1 }, cash_growth_percent: { max: 5, step: 0.05 }, crypto_growth_percent: { max: 25, step: 0.5 },
    property_growth_percent: { max: 10, step: 0.1 }
  }.freeze
  AGE_SCALES = {
    back_to_work_age: [ 30, 70 ], retirement_age: [ 40, 75 ], end_age: [ 75, 105 ], social_security_age: [ 62, 70 ]
  }.freeze

  # A figure the setup asks for, of the household or, given one of its people,
  # of them, as a slider. Money for a currency without
  # cents runs to a hundred times the numbers.
  def setup_slider(subject, name, suffix: nil, hint: t("planning.setups.fields.#{name}.hint"), hint_data: {})
    percent = name.end_with?("_percent")
    factor = percent || Money::Currency.new(Current.family.currency).default_precision.positive? ? 1 : 100
    scale = SCALES.fetch(name)

    render DS::SliderField.new(
      name: setup_field_name(subject, name), label: t("planning.setups.fields.#{name}.label"), hint: hint, hint_data: hint_data,
      value: subject.public_send(name), estimate: subject.estimate(name), max: scale[:max] * factor, step: scale[:step] * factor,
      limit: subject.class::LIMITS.fetch(name).end, unit: percent ? :percent : :money, currency: Current.family.currency, suffix: suffix
    )
  end

  # What one type of account grows by, with what is left of it after inflation,
  # which the browser works out again as either moves.
  def setup_growth_slider(setup, type)
    name = :"#{type}_growth_percent"
    texts = %w[gain loss level].index_with { |change| t("planning.setups.steps.growth.real.#{change}", rate: "RATE") }
    real = setup.real_growth(name).round(1)
    change = real.zero? ? "level" : (real.positive? ? "gain" : "loss")

    setup_slider(setup, name, hint: texts[change].sub("RATE", number_to_percentage(real.abs, precision: 1, strip_insignificant_zeros: true)),
                              hint_data: { plan_setup_target: "realGrowth", field: name, **texts.symbolize_keys })
  end

  # A month of one of the expenses the plan starts from.
  def setup_expense_slider(setup, line)
    factor = Money::Currency.new(Current.family.currency).default_precision.positive? ? 1 : 100

    render DS::SliderField.new(
      name: setup_expense_name(line), label: line.name, hint: line.left_out ? t("planning.setups.steps.spending.left_out.#{line.left_out}") : line.hint,
      value: setup.expense_answer(line), estimate: line.estimate, max: 3_000 * factor, step: 10 * factor,
      limit: RetirementPlan::Setup::EXPENSE_LIMIT.end, unit: :money, currency: Current.family.currency, suffix: t("planning.setups.month_suffix")
    )
  end

  # Ages with an estimate that depends on the person's own.
  ESTIMATED_AGES = %i[back_to_work_age retirement_age].freeze

  # An age, with the year it falls in worked out in the browser as it moves.
  def setup_age_slider(person, name)
    range = person.age_range(name)
    from, to = AGE_SCALES.fetch(name)
    # Someone near the end of the scale still gets room to move.
    from = [ from, person.age || from ].max if name.in?(%i[back_to_work_age retirement_age end_age])
    to = [ to, from + 10 ].max if name != :social_security_age
    to = [ to, range.end ].min if name == :end_age
    every = name == :social_security_age ? 2 : 5

    render DS::SliderField.new(
      name: setup_field_name(person, name), label: t("planning.setups.fields.#{name}.label"), hint: t("planning.setups.fields.#{name}.hint", year: person.birth_year.to_i + person.age_figure(name)),
      hint_data: { plan_setup_target: "year", person: person.earner, field: name, text: t("planning.setups.fields.#{name}.hint", year: "YEAR") },
      value: name.in?(ESTIMATED_AGES) ? person.public_send(name) : person.age_figure(name), estimate: (person.usual_age(name) if name.in?(ESTIMATED_AGES)), min: from, max: to, step: 1,
      ticks: ((to - from) % every).zero? ? (from..to).step(every).to_a : [ from, to ]
    )
  end

  # What each blank field of the form counts as, by its name, where that
  # depends on other answers.
  def setup_estimates(setup)
    ages = setup.people.flat_map { |person| ESTIMATED_AGES.map { |name| [ setup_field_name(person, name), person.usual_age(name) ] } }
    expenses = setup.expense_lines.map { |line| [ setup_expense_name(line), line.estimate&.to_f ] }
    { **(ages + expenses).to_h, setup_field_name(setup, :tax_rate_percent) => setup.estimate(:tax_rate_percent)&.to_f }
  end

  # A plan's dated moments as the chart marks them, before they are saved.
  def setup_markers(setup, simulation)
    setup.moments.each_with_index.filter_map do |moment, index|
      next if moment.year > simulation.last_year

      RetirementPlans::Marker.new(key: "moment-#{index}", kind: :own, year: moment.year, age: moment.year - simulation.birth_year, name: moment.name, symbol: moment.icon)
    end
  end

  private
    def setup_expense_name(line)
      "setup[expenses][#{line.key}]"
    end

    def setup_field_name(subject, name)
      subject.respond_to?(:earner) ? "setup[#{subject.earner}][#{name}]" : "setup[#{name}]"
    end
end
