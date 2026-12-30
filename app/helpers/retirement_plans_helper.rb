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

  # What goes from pay into a workplace plan, and what the employer adds.
  def retirement_stream_contributions(stream)
    percent = ->(rate) { number_to_percentage(rate * 100, precision: 2, strip_insignificant_zeros: true) }
    key = stream.employer_rate.positive? ? "contributes_matched" : "contributes"
    t("retirement_plans.show.#{key}", rate: percent.(stream.contribution_rate), match: percent.(stream.employer_rate))
  end

  # The kinds a line can be given: a new one keeps to the side it was added on.
  def retirement_stream_kinds(stream)
    kinds = RetirementPlan::Stream::KINDS
    stream.new_record? ? kinds.select { |kind| kind.in?(%w[income one_off_income]) == stream.taxed? } : kinds
  end

  # Where each type of income starts and ends when it is added.
  def retirement_stream_spans
    RetirementPlan::Stream::INCOME_TYPES.index_with do |type|
      stream = RetirementPlan::Stream.new(kind: "income", income_type: type).tap(&:default_span)
      { start: stream.start_anchor.to_s, end: stream.end_anchor.to_s }
    end
  end

  # Whether a line waits to start with something the plan never reaches.
  def retirement_stream_never_starts?(stream, moments)
    stream.start_link.present? && RetirementPlan::Timeline.start_of(stream.start_link, moments).nil?
  end

  private
    # The milestone one end is tied to, in words; nil for a plain year.
    def retirement_stream_edge(stream, side)
      return if stream.public_send(:"#{side}_anchor").nil?

      name = stream.public_send(:"#{side}_at_retirement") ? t("planning.milestones.retirement") : stream.public_send(:"#{side}_milestone").name
      edge = stream.public_send(:"#{side}_edge")
      moment = milestone_offset(name, stream.public_send(:"#{side}_offset_years") + (edge == "after" ? 1 : 0))
      edge == "through" ? t("retirement_plans.show.through", moment: moment) : moment
    end
end
