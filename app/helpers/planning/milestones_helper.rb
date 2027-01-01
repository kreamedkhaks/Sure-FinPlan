module Planning::MilestonesHelper
  # The moments something in a plan can be tied to, for a select.
  def milestone_anchor_options(plan, except: nil)
    [ [ t("planning.milestones.retirement"), RetirementPlan::Timeline::RETIREMENT ] ] +
      plan.custom_milestones.reject { |milestone| milestone == except || milestone.new_record? }.map { |milestone| [ milestone.name, milestone.id ] }
  end

  # Retirement and the milestones a menu of moments offers: those not behind yet,
  # and those already `followed`, by id. Their dates are the saved plan's, without
  # what a form has changed.
  def marks_to_follow(plan, followed: [])
    plan = Current.user.retirement_plans.find(plan.id)
    moments = plan.milestone_moments(as_of: Date.current)
    marks = [ RetirementPlans::TimelineComponent::Mark.of(RetirementPlan::Timeline::RETIREMENT, moments[RetirementPlan::Timeline::RETIREMENT], name: t("planning.milestones.retirement"), icon: "tree-palm") ]
    marks += plan.custom_milestones.map { |milestone| RetirementPlans::TimelineComponent::Mark.of(milestone.id, moments[milestone.id], name: milestone.name, icon: milestone.icon) }
    marks.select { |mark| mark.year.nil? || Date.new(mark.year, mark.month || 1, 1) > Date.current || mark.id.in?(followed) }
  end

  # What an amount can be compared with, for a select: the plan's figures, and
  # each account that funds it, with the one already chosen.
  def milestone_measure_options(plan, criterion)
    accounts = Current.family.accounts.where(id: plan.funding_account_ids).or(Current.family.accounts.where(id: criterion.account_id)).order(:name)
    RetirementPlan::MilestoneCriterion::FIGURES.map { |figure| [ t("planning.milestones.metrics.#{figure}").upcase_first, figure ] } +
      accounts.pluck(:name, :id).map { |name, id| [ t("planning.milestones.form.account_option", name: name), id ] }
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
      t("#{scope}.metric.#{criterion.operator}", metric: milestone_measure(criterion), target: milestone_target(criterion, currency: currency))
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

  # What each step of a milestone's panel is set to, in words.
  def milestone_step_texts(milestone)
    scope = "planning.milestones.form.settings"
    {
      "taxes" => milestone.moves? ? tax_home_name(milestone) : t("#{scope}.same_taxes"),
      "settings" => t(!milestone.active? ? "#{scope}.off" : (milestone.show_on_chart? ? "#{scope}.on_chart" : "#{scope}.off_chart")),
      "look" => milestone.notes.present? ? truncate(milestone.notes, length: 60, escape: false) : t("#{scope}.no_notes")
    }
  end

  private
    def milestone_measure(criterion)
      return t("planning.milestones.metrics.#{criterion.metric}") unless criterion.metric == "account"

      criterion.account&.name || t("planning.milestones.metrics.missing_account")
    end

    def milestone_target(criterion, currency:)
      if criterion.target == "multiple"
        t("planning.milestones.targets.multiple", count: number_with_precision(criterion.amount, precision: 1, strip_insignificant_zeros: true))
      else
        amount = Money.new(criterion.amount, currency).format(precision: 0)
        criterion.target == "future" ? t("planning.milestones.targets.future", amount: amount) : amount
      end
    end
end
