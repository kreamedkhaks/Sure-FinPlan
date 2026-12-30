module PlanSetupHelper
  # How far each slider reaches; a larger number can still be typed.
  SCALES = {
    tax_rate_percent: { max: 50, step: 0.5 }, salary: { max: 250_000, step: 1_000 }, contribution_percent: { max: 25, step: 1 },
    match_percent: { max: 25, step: 0.5 }, bonus: { max: 50_000, step: 500 }, pension: { max: 5_000, step: 50 },
    other_income: { max: 5_000, step: 50 }, social_security: { max: 5_000, step: 50 }, monthly_spending: { max: 15_000, step: 50 }
  }.freeze
  AGE_SCALES = {
    back_to_work_age: [ 30, 70 ], retirement_age: [ 40, 75 ], end_age: [ 75, 105 ], social_security_age: [ 62, 70 ]
  }.freeze

  # A figure the setup asks for, as a slider. Money for a currency without
  # cents runs to a hundred times the numbers.
  def setup_slider(setup, name, suffix: nil)
    percent = name.end_with?("_percent")
    factor = percent || Money::Currency.new(Current.family.currency).default_precision.positive? ? 1 : 100
    scale = SCALES.fetch(name)

    render DS::SliderField.new(
      name: "setup[#{name}]", label: t("planning.setups.fields.#{name}.label"), hint: t("planning.setups.fields.#{name}.hint"),
      value: setup.public_send(name), estimate: setup.estimate(name), max: scale[:max] * factor, step: scale[:step] * factor,
      limit: RetirementPlan::Setup::LIMITS.fetch(name).end, unit: percent ? :percent : :money, currency: Current.family.currency, suffix: suffix
    )
  end

  # An age, with the year it falls in worked out in the browser as it moves.
  def setup_age_slider(setup, name)
    range = setup.age_range(name)
    from, to = AGE_SCALES.fetch(name)
    # Someone near the end of the scale still gets room to move.
    from = [ from, setup.age || from ].max if name.in?(%i[back_to_work_age retirement_age end_age])
    to = [ to, from + 10 ].max if name != :social_security_age
    to = [ to, range.end ].min if name == :end_age
    every = name == :social_security_age ? 2 : 5

    render DS::SliderField.new(
      name: "setup[#{name}]", label: t("planning.setups.fields.#{name}.label"), hint: t("planning.setups.fields.#{name}.hint", year: setup.birth_year.to_i + setup.age_figure(name)),
      hint_data: { plan_setup_target: "year", field: name, text: t("planning.setups.fields.#{name}.hint", year: "YEAR") },
      value: setup.age_figure(name), min: from, max: to, step: 1,
      ticks: ((to - from) % every).zero? ? (from..to).step(every).to_a : [ from, to ]
    )
  end
end
