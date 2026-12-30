# frozen_string_literal: true

# The plan's years as a line, with a handle where an item starts and one where it
# ends. Dragging a handle onto a milestone ties that end to it. The handles
# follow the form's fields and write to them, through the `plan-timeline`
# controller around both.
class RetirementPlans::TimelineComponent < ViewComponent::Base
  TICKS = 5

  # `from` is the first whole year after the milestone, which is where it sits.
  Mark = Data.define(:id, :name, :icon, :year, :from)

  attr_reader :first_year, :last_year, :birth_year, :marks, :color

  # The plan's milestones with a known year, retirement among them.
  def self.marks(plan, simulation:, name:)
    moments = simulation.moments
    retirement = Mark.new(id: RetirementPlan::Timeline::RETIREMENT, name: name, icon: "tree-palm", year: simulation.retirement_year, from: simulation.retirement_year)
    [ retirement ] + plan.custom_milestones.filter_map do |milestone|
      moment = moments[milestone.id]
      Mark.new(id: milestone.id, name: milestone.name, icon: milestone.icon, year: moment.year, from: moment.next_year) if moment
    end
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
    marks.select { |mark| mark.from.between?(first_year, last_year + 1) }
  end

  # A year's 1 January along the line, in percent.
  def position(year)
    ((year - first_year) * 100.0 / (last_year + 1 - first_year)).round(3)
  end

  def ticks
    step = [ 5, 10, 20 ].find { |years| (last_year - first_year) / years <= TICKS } || 25
    (first_year..last_year).select { |year| (year % step).zero? }
  end
end
