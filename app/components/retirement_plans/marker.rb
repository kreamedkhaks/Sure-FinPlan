# frozen_string_literal: true

# A point on the plan's path as the chart and the milestone list both show it:
# a FI milestone, one of the user's own, or retirement. One of the user's own
# brings its `name` and `symbol`.
#
# `year` and `month` are nil when it is already behind the user or not reached
# in the plan.
# `progress` is how much of a FI milestone today's savings make up, in percent.
RetirementPlans::Marker = Data.define(:key, :kind, :year, :month, :age, :reached_already, :progress, :name, :symbol, :on_chart) do
  def initialize(key:, kind:, year:, age:, month: nil, reached_already: false, progress: nil, name: nil, symbol: nil, on_chart: true)
    super
  end

  # A plan's milestones, its user's own among them, with retirement.
  def self.all(simulation:, milestones:, fi_number:, own: [])
    retirement = simulation.retirement_year

    milestones.map { |milestone| self.for(milestone, current_assets: simulation.current_assets, fi_number: fi_number) } +
      own.select(&:active?).map { |milestone| own_marker(milestone, simulation) } +
      [ new(key: "retirement", kind: :retirement, year: retirement, month: simulation.retirement_on&.month || 1, age: retirement - simulation.birth_year) ]
  end

  def self.for(milestone, current_assets:, fi_number:)
    fraction = RetirementPlan::Milestones::FRACTIONS[milestone.key]
    progress = (current_assets / (fi_number * fraction) * 100).floor.clamp(0, 100) if fraction && fi_number&.positive?

    new(key: milestone.key, kind: :milestone, year: milestone.year, month: milestone.month, age: milestone.age,
        reached_already: milestone.reached_already, progress: progress)
  end

  def self.own_marker(milestone, simulation)
    moment = simulation.moments[milestone.id]
    year, month = moment.year, moment.month if moment && !moment.reached_already

    new(key: milestone.id, kind: :own, year: year, month: month, age: year && year - simulation.birth_year, reached_already: moment&.reached_already || false,
        name: milestone.name, symbol: milestone.icon, on_chart: milestone.show_on_chart?)
  end

  # "March 2035", or only the year where the month isn't known.
  def date
    month ? I18n.l(Date.new(year, month, 1), format: :month_year) : year
  end

  def reached?
    reached_already || year.present?
  end

  def icon
    symbol || { milestone: "flag", retirement: "tree-palm" }.fetch(kind)
  end

  def tone
    return :neutral unless reached?

    { milestone: :planning, own: :planning, retirement: :success }.fetch(kind)
  end
end
