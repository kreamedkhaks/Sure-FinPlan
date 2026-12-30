# frozen_string_literal: true

# A plan's milestones beside the savings they fall on: as a list, or one of them
# open for changes. Formatting only: when each comes is RetirementPlan::Timeline's.
class RetirementPlans::MilestonesSectionComponent < ViewComponent::Base
  attr_reader :plan, :outlook, :currency

  # Given a block, that takes the list's place: the milestone being added or changed.
  #
  # @param editing [RetirementPlan::Milestone, nil] the one being added or changed
  # @param saved [RetirementPlan::Outlook, nil] the plan as it was saved, drawn
  #   as dashes, where `outlook` has changes that aren't
  # @param preview [Boolean] only what they come to, for its Turbo frame
  # @param errors [Array<String>] why the changes can't be drawn
  # @param texts [Hash] what the panel's rows now say, by step
  def initialize(plan:, outlook:, currency:, editing: nil, saved: nil, preview: false, errors: [], texts: {})
    @plan = plan
    @outlook = outlook
    @currency = currency
    @editing = editing
    @saved = saved
    @preview = preview
    @errors = errors
    @texts = texts
  end

  def call
    chart_part = ->(part) { part.with_chart { render(chart) } if chart? }
    return render(RetirementPlans::SectionOutlookComponent.new(**outlook_options), &chart_part) if @preview

    render RetirementPlans::SectionComponent.new(id: "plan-milestones", groups: []) do |section|
      section.with_outlook(**outlook_options, &chart_part)
      @editing ? section.with_panel { content } : section.with_footer { render(list) }
    end
  end

  private
    def list
      RetirementPlans::MilestoneListComponent.new(plan: plan, moments: plan.milestone_moments(as_of: outlook.as_of), as_of: outlook.as_of, currency: currency)
    end

    def outlook_options
      { figures: figures, chart_title: t("planning.sections.milestones.chart"), chart_hint: t("planning.sections.chart_hint"), errors: @errors, texts: @texts }
    end

    # When the one being changed comes.
    def figures
      return [] if @editing.nil? || (@editing.new_record? && !@preview)

      was = when_in(@saved) if @saved && @editing.persisted?
      now = when_in(outlook)
      [ RetirementPlans::SectionComponent::Figure.new(label: t("planning.sections.milestones.happens"), value: now, hint: (t("planning.sections.was", amount: was) if was && was != now)) ]
    end

    def when_in(outlook)
      return t("planning.milestones.list.off") unless outlook.plan.custom_milestones.find { |milestone| milestone.id == @editing.id }&.active?

      moment = outlook.plan.milestone_moments(as_of: outlook.as_of)[@editing.id]
      return helpers.milestone_status(moment, as_of: outlook.as_of) if moment.nil? || moment.reached_already

      date = l(Date.new(moment.year, moment.month, 1), format: :month_year)
      plan.birth_year ? t("retirement_plans.planner.milestones.in_year", year: date, age: moment.year - plan.birth_year) : date
    end

    def chart?
      simulation.present? && simulation.rows.size >= 2
    end

    def chart
      moved = @saved&.simulation && RetirementPlans::SectionComponent.compared(savings_in(@saved.simulation), savings_in(simulation))
      RetirementPlans::ProjectionChartComponent.new(
        id: "plan-milestones-chart", simulation: simulation, currency: currency,
        markers: RetirementPlans::Marker.all(simulation: simulation, milestones: [], fi_number: nil, own: plan.custom_milestones),
        compared: (@saved.simulation if moved), compared_name: t("planning.sections.saved_plan")
      )
    end

    def simulation
      outlook.simulation
    end

    def savings_in(simulation)
      simulation.rows.to_h { |row| [ row.year, row.end_value_real ] }
    end
end
