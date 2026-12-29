module RetirementPlansHelper
  # When a line of the plan is paid: once, every so many years, or each month
  # or year of its span.
  def retirement_stream_timing(stream)
    from = retirement_stream_edge(stream, :start) || stream.start_year || t("retirement_plans.show.now")
    to = retirement_stream_edge(stream, :end) || stream.end_year || t("retirement_plans.show.end_age")

    if stream.one_off? && stream.every_years.nil?
      t("retirement_plans.show.stream_once", year: from)
    elsif stream.one_off?
      t("retirement_plans.show.stream_repeats", count: stream.every_years, from: from, to: to)
    elsif stream.amount_period == "month"
      t("retirement_plans.show.stream_months", from: from, to: to)
    else
      t("retirement_plans.show.stream_years", from: from, to: to)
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
