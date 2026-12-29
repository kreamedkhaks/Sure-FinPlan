# frozen_string_literal: true

# A point on the plan's path as the chart and the milestone list both show it:
# a FI milestone, one of the user's own, retirement, or the year the money runs
# out. One of the user's own brings its `name` and `symbol`.
#
# `year` is nil when it is already behind the user or not reached in the plan.
# `progress` is how much of a FI milestone today's savings make up, in percent.
RetirementPlans::Marker = Data.define(:key, :kind, :year, :age, :reached_already, :progress, :name, :symbol, :on_chart) do
  def initialize(key:, kind:, year:, age:, reached_already: false, progress: nil, name: nil, symbol: nil, on_chart: true)
    super
  end

  # A plan's milestones, its user's own among them, with retirement and the
  # year the money runs out.
  def self.all(simulation:, milestones:, fi_number:, own: [])
    dated = { retirement: simulation.retirement_year, depletion: simulation.depletion_year }.compact

    milestones.map { |milestone| self.for(milestone, current_assets: simulation.current_assets, fi_number: fi_number) } +
      own.select(&:active?).map { |milestone| own_marker(milestone, simulation) } +
      dated.map { |kind, year| new(key: kind.to_s, kind: kind, year: year, age: year - simulation.birth_year) }
  end

  def self.for(milestone, current_assets:, fi_number:)
    fraction = RetirementPlan::Milestones::FRACTIONS[milestone.key]
    progress = (current_assets / (fi_number * fraction) * 100).floor.clamp(0, 100) if fraction && fi_number&.positive?

    new(key: milestone.key, kind: :milestone, year: milestone.year, age: milestone.age,
        reached_already: milestone.reached_already, progress: progress)
  end

  def self.own_marker(milestone, simulation)
    moment = simulation.moments[milestone.id]
    year = moment.year if moment && !moment.reached_already

    new(key: milestone.id, kind: :own, year: year, age: year && year - simulation.birth_year, reached_already: moment&.reached_already || false,
        name: milestone.name, symbol: milestone.icon, on_chart: milestone.show_on_chart?)
  end

  def reached?
    reached_already || year.present?
  end

  def icon
    symbol || { milestone: "flag", retirement: "tree-palm", depletion: "triangle-alert" }.fetch(kind)
  end

  def tone
    return :neutral unless reached?

    { milestone: :planning, own: :planning, retirement: :success, depletion: :warning }.fetch(kind)
  end
end
