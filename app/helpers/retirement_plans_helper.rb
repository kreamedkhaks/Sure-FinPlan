module RetirementPlansHelper
  # When a line of the plan is paid: once, every so many years, or each month
  # or year of its span.
  def retirement_stream_timing(stream)
    from = retirement_stream_edge(stream, :start) || stream_month(stream.start_year, stream.start_month) || t("retirement_plans.show.now")
    to = retirement_stream_edge(stream, :end) || stream_month(stream.end_year, stream.end_month) || t("retirement_plans.show.end_age")

    if stream.one_off? && stream.every_years.nil?
      t("retirement_plans.show.stream_once", year: from)
    elsif stream.one_off?
      t("retirement_plans.show.stream_repeats", count: stream.every_years, from: from, to: to)
    else
      t("retirement_plans.show.stream_spans.#{stream.amount_period}", from: from, to: to)
    end
  end

  # A year, with its month where one is given.
  def stream_month(year, month)
    year && month ? l(Date.new(year, month, 1), format: :short_month_year) : year
  end

  # The months a line can start or end in.
  def retirement_stream_months
    I18n.t("date.month_names").compact.each.with_index(1).to_a
  end

  # The years of a line's lower pay, and the share of pay it is.
  def retirement_stream_part_time(stream)
    t("retirement_plans.show.part_time", share: number_to_percentage(stream.part_time_share_percent, precision: 2, strip_insignificant_zeros: true),
                                         from: part_time_edge(stream, :part_time_from), to: part_time_edge(stream, :part_time_to))
  end

  # An income's type, and whose it is.
  def retirement_stream_kind(stream)
    type = t("retirement_plans.income_types.#{stream.income_type || "other"}")
    stream.earner == "partner" ? t("retirement_plans.show.partners", type: type) : type
  end

  # When a line is paid, after its type of income where its name leaves that out.
  def retirement_stream_line(stream)
    timing = retirement_stream_timing(stream)
    kind = retirement_stream_kind(stream) if stream.income?
    return timing.upcase_first if kind.nil? || kind.casecmp?(stream.name.to_s)

    "#{kind} · #{timing}"
  end

  # What goes from pay into retirement accounts, and what the employer adds: of
  # an income, or of one of its contributions.
  def retirement_stream_contributions(stream, own: stream.contribution_rate, employer: stream.employer_rate)
    percent = ->(rate) { number_to_percentage(rate * 100, precision: 2, strip_insignificant_zeros: true) }
    key = employer.positive? ? "contributes_matched" : "contributes"
    rates = t("retirement_plans.show.#{key}", rate: percent.(own), match: percent.(employer))
    stream.annual_bonus.positive? && !stream.include_bonus? ? t("planning.bonus.salary_only", rates:) : rates
  end

  def retirement_stream_bonus(stream)
    return unless stream.annual_bonus.positive?

    amount = Money.new(stream.annual_bonus, stream.currency).format
    return amount if stream.bonus_kind == "amount"

    t("planning.bonus.share", rate: number_to_percentage(stream.bonus, precision: 2, strip_insignificant_zeros: true), amount:)
  end

  # What the yearly limit of a kind of account comes to, in words.
  def contribution_limit_text(rule)
    table = RetirementPlan::ContributionLimits::TABLE.dig(:limits, rule)
    money = ->(amount) { Money.new(amount, "USD").format(precision: 0) }
    caught_up = table.fetch(:catch_up, [])
    scope = "retirement_plans.streams.form.contribution.limits"
    [
      t("#{scope}.#{table[:family] ? "hsa" : table[:both] ? "both" : "employee"}", year: RetirementPlan::ContributionLimits::YEAR, amount: money.(table[:both] || table[:employee]),
                                                                                    family: money.(table[:family].to_i)),
      (t("#{scope}.total", amount: money.(table[:total])) if table[:total]),
      (t("#{scope}.catch_up.#{caught_up.size}", amount: money.(caught_up.first.last), more: money.(caught_up.second.to_a.last.to_i), age: caught_up.first.first) if caught_up.any?),
      t("#{scope}.grows")
    ].compact.join(" ")
  end

  # What a line can be, by group.
  def retirement_stream_preset_options(side)
    RetirementPlan::Preset.grouped(side).map do |group, presets|
      [ t("planning.sections.groups.#{group}"), presets.map { |preset| [ preset.name, preset.key ] } ]
    end
  end

  # The fields each preset fills in on a new line.
  def retirement_stream_presets(side, outlook:)
    RetirementPlan::Preset.grouped(side).values.flatten.to_h do |preset|
      line = preset.apply(RetirementPlan::Stream.new, outlook: outlook)
      fields = %i[name frequency every_years start_anchor start_year start_month end_anchor end_year end_month].index_with { |field| line.public_send(field).to_s }
      fields.merge!(amount: plan_number(line.amount), growth_rate_percent: plan_number(line.growth_rate_percent)) if line.amount
      [ preset.key, fields ]
    end
  end

  # What to know about the price of insurance that goes by income, by preset:
  # where the estimate comes from, or what is asked for without one.
  def insurance_price_hints(outlook)
    plan = outlook.plan
    estimate = RetirementPlan::PremiumEstimate.new(plan, as_of: outlook.as_of)
    from_now = estimate.marketplace && RetirementPlan::Preset.find("marketplace").over_by_retirement?(outlook)
    { "marketplace" => estimate.marketplace, "medicare" => estimate.medicare }.transform_values.with_index do |price, index|
      kind = %w[marketplace medicare][index]
      [ (t("retirement_plans.streams.form.insurance.#{kind}_estimate", count: price.people, year: RetirementPlan::HealthCosts::MEDICARE[:year]) if price),
        t("retirement_plans.streams.form.insurance.#{kind}"),
        (t("retirement_plans.streams.form.insurance.from_now") if from_now && kind == "marketplace"),
        (t("retirement_plans.streams.form.insurance.needs_taxes") unless plan.bracket_taxes?) ].compact.join(" ")
    end
  end

  # When a line starts or ends, as its button says it.
  def retirement_stream_moment(stream, side)
    retirement_stream_edge(stream, side) || stream_month(stream.public_send(:"#{side}_year"), stream.public_send(:"#{side}_month")) || plan_timeline_words[side]
  end

  # The same words for the plan-timeline controller, which fills in the capitals.
  def plan_timeline_words
    offsets = %i[after before].index_with { |way| [ 1, 2 ].map { |count| t("planning.milestones.offset.#{way}", count: count, name: "NAME").sub(count.to_s, "COUNT") } }
    { start: t("retirement_plans.streams.form.start_year_placeholder"), end: t("retirement_plans.streams.form.end_year_placeholder"),
      through: t("retirement_plans.show.through", moment: "MOMENT"), never: t("planning.panel.not_reached"), **offsets }
  end

  # For the form around a RetirementPlans::PanelComponent: each change goes to
  # the controller that draws the chart again. `action` is what else follows one.
  # In a dialog the form stays in its frame, so a mistake is shown over the page.
  def plan_panel_form_data(action: nil, dialog: nil, **data)
    panel = "input->plan-panel#changed change->plan-panel#changed moment-menu:changed->plan-panel#changed moment-menu:settled->plan-panel#settled submit->plan-panel#wait turbo:submit-start->plan-panel#submitting turbo:submit-end->plan-panel#submitted"
    { turbo_frame: dialog ? "modal" : "_top", plan_panel_target: "form", action: [ panel, action ].compact.join(" "), **data }
  end

  # What that controller sends the form with, to the chart's own frame.
  def plan_panel_preview_button(url, dialog: nil)
    outlook = RetirementPlans::SectionOutlookComponent
    tag.button(type: "submit", hidden: true, formaction: url, data: { plan_panel_target: "previewButton", turbo_frame: dialog ? outlook::DIALOG_FRAME : outlook::FRAME })
  end

  # Added from a dialog, rather than on a page of its own.
  def plan_dialog?
    turbo_frame_request_id == "modal"
  end

  # A figure for a number field, without zeros it doesn't need. Text that is no
  # number is given back as it was typed.
  def plan_number(value)
    value.is_a?(Numeric) ? number_with_precision(value, precision: 2, strip_insignificant_zeros: true, delimiter: "", locale: :en) : value
  end

  # What each step of a line's panel is set to, in words.
  def retirement_stream_step_texts(stream)
    percent = ->(rate) { number_to_percentage(rate, precision: 2, strip_insignificant_zeros: true) }
    texts = {
      "bonus" => retirement_stream_bonus(stream),
      "details" => [ RetirementPlan::Preset.for(stream).name, (t("retirement_plans.streams.form.earners.#{stream.earner || "you"}") if stream.income?) ].compact.join(" · "),
      "flexibility" => (t("retirement_plans.streams.form.summary.#{stream.flexibility}", share: stream.flexible_percent) if stream.classifiable?),
      "time" => retirement_stream_timing(stream),
      "change" => retirement_stream_change(stream),
      "tax" => stream.taxed_by_bracket? ? t("planning.panel.by_bracket") : (percent.(stream.tax_rate_percent) if stream.tax_rate&.positive?),
      "contributions" => (retirement_stream_contributions(stream) if (stream.contribution_rate + stream.employer_rate).positive?),
      "part_time" => (retirement_stream_part_time(stream) if stream.part_time?)
    }.transform_values { |text| text&.upcase_first || t("planning.panel.none") }
    icon = DS::FilledIcon.new(icon: RetirementPlans::LinesSectionComponent.icon_of(stream), hex_color: RetirementPlans::LinesSectionComponent.color_of(stream), size: "lg", rounded: true)
    texts.merge("icon" => render(icon))
  end

  # How a line's amount moves against prices.
  def retirement_stream_change(stream)
    return t("planning.panel.fixed") unless stream.indexed

    rate = stream.growth_rate.to_d
    return t("planning.panel.keeps_up") if rate.zero?

    t("retirement_plans.show.growth.#{rate.positive? ? "faster" : "slower"}", rate: number_to_percentage(rate.abs * 100, precision: 2, strip_insignificant_zeros: true))
  end

  # Whether a line waits to start with something the plan never reaches.
  def retirement_stream_never_starts?(stream, moments)
    stream.start_link.present? && RetirementPlan::Timeline.start_of(stream.start_link, moments).nil?
  end

  private
    # Either end of part-time years, as its milestone or its month.
    def part_time_edge(stream, side)
      return stream_month(stream.public_send(side), stream.public_send(:"#{side}_month")) if stream.public_send(:"#{side}_anchor").nil?

      stream.public_send(:"#{side}_at_retirement") ? t("planning.milestones.retirement") : stream.public_send(:"#{side}_milestone")&.name
    end

    # The milestone one end is tied to, in words; nil for a plain year.
    def retirement_stream_edge(stream, side)
      return if stream.public_send(:"#{side}_anchor").nil?

      name = stream.public_send(:"#{side}_at_retirement") ? t("planning.milestones.retirement") : stream.public_send(:"#{side}_milestone").name
      edge = stream.public_send(:"#{side}_edge")
      moment = milestone_offset(name, stream.public_send(:"#{side}_offset_years") + (edge == "after" ? 1 : 0))
      edge == "through" ? t("retirement_plans.show.through", moment: moment) : moment
    end
end
