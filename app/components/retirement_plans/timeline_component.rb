# frozen_string_literal: true

# The plan's years as a line, with a handle where an item starts and one where it
# ends. Dragging a handle onto a milestone ties that end to it. The handles
# follow the form's fields and write to them, through the `plan-timeline`
# controller around both.
class RetirementPlans::TimelineComponent < ViewComponent::Base
  TICKS = 5

  # `from` is when what starts with the milestone does, which is where it sits: a
  # year and twelfths of one for the months. `year` is its own. Both are nil for
  # one the plan never reaches.
  Mark = Data.define(:id, :name, :icon, :year, :month, :from) do
    def self.of(milestone_id, moment, name:, icon:)
      new(id: milestone_id, name: name, icon: icon, year: moment&.year, month: moment&.month, from: (moment.from / 12.0 if moment))
    end

    def retirement?
      id == RetirementPlan::Timeline::RETIREMENT
    end
  end

  attr_reader :first_year, :last_year, :birth_year, :marks, :color

  # The plan's milestones, retirement first.
  def self.marks(plan, simulation:, name:)
    moments = simulation&.moments || {}
    retirement = moments[RetirementPlan::Timeline::RETIREMENT]
    retirement ||= RetirementPlan::Timeline::Moment.new(year: simulation.retirement_year) if simulation
    [ Mark.of(RetirementPlan::Timeline::RETIREMENT, retirement, name: name, icon: "tree-palm") ] +
      plan.custom_milestones.map { |milestone| Mark.of(milestone.id, moments[milestone.id], name: milestone.name, icon: milestone.icon) }
  end

  def initialize(first_year:, last_year:, birth_year:, marks:, color:)
    @first_year = first_year
    @last_year = last_year
    @birth_year = birth_year
    @marks = marks
    @color = color
  end

  def render?
    last_year > first_year
  end

  def visible_marks
    marks.select { |mark| mark.from&.between?(first_year, last_year + 1) }
  end

  # The color a milestone has everywhere.
  def self.color_of(mark)
    mark.retirement? ? "bg-success" : "bg-planning"
  end

  # A year's 1 January along the line, in percent.
  def position(year)
    ((year - first_year) * 100.0 / (last_year + 1 - first_year)).round(3)
  end

  def pin(mark, **attributes)
    tag.div(class: "absolute top-1 -translate-x-1/2 flex flex-col items-center", **attributes) do
      safe_join([
        tag.span(mark && helpers.icon(mark.icon, size: "xs", color: "current"), class: class_names("w-6 h-6 rounded-md text-inverse flex items-center justify-center", mark ? self.class.color_of(mark) : "bg-planning"), data: { slot: "icon" }),
        tag.span(class: "w-px h-5 bg-inverse opacity-30")
      ])
    end
  end

  def ticks
    step = [ 5, 10, 20 ].find { |years| (last_year - first_year) / years <= TICKS } || 25
    (first_year..last_year).select { |year| (year % step).zero? }
  end
end
