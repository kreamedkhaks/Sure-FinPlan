module Planning::MilestonesHelper
  # The moments something in a plan can be tied to, for a select.
  def milestone_anchor_options(plan, except: nil)
    [ [ t("planning.milestones.retirement"), RetirementPlan::Timeline::RETIREMENT ] ] +
      plan.custom_milestones.reject { |milestone| milestone == except || milestone.new_record? }.map { |milestone| [ milestone.name, milestone.id ] }
  end

  # What makes a milestone happen, in words, in the order it is read.
  def milestone_conditions(milestone, currency:)
    milestone.criteria.each_with_index.map do |criterion, index|
      text = milestone_condition(criterion, currency: currency)
      index.zero? ? text.upcase_first : "#{t("planning.milestones.form.joiners.#{criterion.joiner}").downcase} #{text}"
    end.join(" ")
  end

  def milestone_condition(criterion, currency:)
    scope = "planning.milestones.conditions"
    case criterion.subject
    when "year", "age"
      t("#{scope}.#{criterion.subject}.#{criterion.operator}", value: criterion.public_send(criterion.subject))
    when "milestone"
      name = criterion.at_retirement? ? t("planning.milestones.retirement") : criterion.other_milestone&.name
      after = criterion.operator == "after"
      t("#{scope}.milestone.#{after ? "at" : criterion.operator}", moment: milestone_offset(name, criterion.offset_years + (after ? 1 : 0)))
    else
      t("#{scope}.metric.#{criterion.operator}", metric: t("planning.milestones.metrics.#{criterion.metric}"), target: milestone_target(criterion, currency: currency))
    end
  end

  # "3 years after House", "2 years before Retirement", or just the name.
  def milestone_offset(name, years)
    return name if years.zero?

    t("planning.milestones.offset.#{years.positive? ? "after" : "before"}", count: years.abs, name: name)
  end

  def milestone_status(moment, as_of:)
    if moment.nil?
      t("retirement_plans.planner.milestones.out_of_reach")
    elsif moment.reached_already
      t("retirement_plans.planner.milestones.reached")
    elsif moment.year <= as_of.year
      t("retirement_plans.planner.milestones.this_year")
    else
      t("retirement_plans.planner.milestones.in_years", count: moment.year - as_of.year)
    end
  end

  private
    def milestone_target(criterion, currency:)
      if criterion.target == "multiple"
        t("planning.milestones.targets.multiple", count: number_with_precision(criterion.amount, precision: 1, strip_insignificant_zeros: true))
      else
        amount = Money.new(criterion.amount, currency).format(precision: 0)
        criterion.target == "future" ? t("planning.milestones.targets.future", amount: amount) : amount
      end
    end
end
