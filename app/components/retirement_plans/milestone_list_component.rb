# frozen_string_literal: true

# A plan's milestones by when they come: those behind today, those ahead,
# those never reached, and those switched off. Retirement and the end of the
# plan are among them, set in the plan's settings.
class RetirementPlans::MilestoneListComponent < ViewComponent::Base
  Entry = Data.define(:milestone, :key, :name, :icon, :year, :month) do
    def initialize(month: nil, **) = super

    def date
      month ? I18n.l(Date.new(year, month, 1), format: :short_month_year) : year.to_s
    end
  end

  attr_reader :plan, :as_of, :currency

  # @param moments [Hash] when each happens (RetirementPlan#milestone_moments)
  def initialize(plan:, moments:, as_of:, currency:)
    @plan = plan
    @moments = moments
    @as_of = as_of
    @currency = currency
  end

  def sections
    active, off = entries.partition { |entry| entry.milestone.nil? || entry.milestone.active? }
    reached, rest = active.partition { |entry| behind?(entry) }
    ahead, never = rest.partition(&:year)

    { reached: reached, ahead: ahead, never: never, off: off }.reject { |_, list| list.empty? }
  end

  # Those the user asked to be warned about, by name.
  def missed
    entries.filter_map { |entry| entry.name if entry.milestone&.active? && entry.milestone.warn_if_never? && entry.year.nil? }
  end

  def moment(entry)
    @moments[entry.milestone.id] if entry.milestone
  end

  # Nothing for an amount the user has already: when they got there is not
  # known.
  def when_text(entry)
    return if entry.year.nil? || (behind?(entry) && entry.year == as_of.year)

    if plan.birth_year && entry.year >= plan.birth_year
      t("retirement_plans.planner.milestones.in_year", year: entry.date, age: entry.year - plan.birth_year)
    else
      entry.date
    end
  end

  def status(entry)
    helpers.milestone_status(entry.year && RetirementPlan::Timeline::Moment.new(year: entry.year, reached_already: behind?(entry)), as_of: as_of)
  end

  def tone(entry)
    return :neutral if entry.milestone && !entry.milestone.active?

    behind?(entry) ? :success : (entry.year ? :indigo : :warning)
  end

  # As its mark on the charts has it.
  def color_of(entry)
    return "var(--color-planning)" if entry.milestone

    entry.key == "retirement" ? "var(--color-success)" : "var(--color-gray-500)"
  end

  private
    def behind?(entry)
      moment(entry)&.reached_already || (entry.year.present? && entry.year < as_of.year)
    end

    def entries
      @entries ||= (custom + built_in).sort_by.with_index { |entry, index| [ entry.year || Float::INFINITY, entry.month || 0, index ] }
    end

    def custom
      plan.custom_milestones.includes(criteria: :other_milestone).map do |milestone|
        moment = @moments[milestone.id]
        Entry.new(milestone: milestone, key: milestone.id, name: milestone.name, icon: milestone.icon, year: moment&.year, month: moment&.month)
      end
    end

    def built_in
      [
        Entry.new(milestone: nil, key: "retirement", name: t("planning.milestones.retirement"), icon: "tree-palm", year: retirement&.year, month: retirement&.month),
        Entry.new(milestone: nil, key: "end", name: t("planning.milestones.end_of_plan"), icon: "calendar-check", year: plan.birth_year && plan.birth_year + plan.end_age)
      ].select { |entry| entry.key == "retirement" || entry.year }
    end

    def retirement
      @moments[RetirementPlan::Timeline::RETIREMENT] || (plan.retirement_date if plan.mode != "fire")
    end
end
