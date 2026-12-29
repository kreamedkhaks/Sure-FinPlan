# frozen_string_literal: true

# A point on the plan's path as the chart and the milestone list both show it:
# a FI milestone, retirement, or the year the money runs out.
#
# `year` is nil when it is already behind the user or not reached in the plan.
# `progress` is how much of a FI milestone today's savings make up, in percent.
RetirementPlans::Marker = Data.define(:key, :kind, :year, :age, :reached_already, :progress) do
  def initialize(key:, kind:, year:, age:, reached_already: false, progress: nil)
    super
  end

  # A plan's milestones, with retirement and the year the money runs out.
  def self.all(simulation:, milestones:, fi_number:)
    dated = { retirement: simulation.retirement_year, depletion: simulation.depletion_year }.compact

    milestones.map { |milestone| self.for(milestone, current_assets: simulation.current_assets, fi_number: fi_number) } +
      dated.map { |kind, year| new(key: kind.to_s, kind: kind, year: year, age: year - simulation.birth_year) }
  end

  def self.for(milestone, current_assets:, fi_number:)
    fraction = RetirementPlan::Milestones::FRACTIONS[milestone.key]
    progress = (current_assets / (fi_number * fraction) * 100).floor.clamp(0, 100) if fraction && fi_number&.positive?

    new(key: milestone.key, kind: :milestone, year: milestone.year, age: milestone.age,
        reached_already: milestone.reached_already, progress: progress)
  end

  def reached?
    reached_already || year.present?
  end

  def icon
    { milestone: "flag", retirement: "tree-palm", depletion: "triangle-alert" }.fetch(kind)
  end

  def tone
    return :neutral unless reached?

    { milestone: :planning, retirement: :success, depletion: :warning }.fetch(kind)
  end
end
