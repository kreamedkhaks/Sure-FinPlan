module RetirementPlansHelper
  # When a line of the plan is paid: once, every so many years, or each month
  # or year of its span.
  def retirement_stream_timing(stream)
    from = stream.start_year || t("retirement_plans.show.now")
    to = stream.end_year || t("retirement_plans.show.end_age")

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
end
