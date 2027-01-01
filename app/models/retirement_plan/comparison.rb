# Two of a user's plans side by side, from the same balances on the same date.
# Differences are the second plan's figure less the first's.
class RetirementPlan::Comparison
  Side = Data.define(:plan, :outlook, :simulation, :net_worth, :estate) do
    def retirement_year = simulation&.retirement_year
    def retirement_age = retirement_year && retirement_year - plan.birth_year
    def at_retirement = net_worth&.at_retirement&.total
    def at_end = net_worth&.at_end&.total
    def net_estate = estate&.net
    def taxes = simulation&.lifetime_taxes
    def penalties = simulation&.lifetime_penalties
    def health = simulation&.lifetime_health

    def path
      RetirementPlan::StrategyPath.of(simulation: simulation, net_worth: net_worth, terms: plan.estate_terms)
    end
  end

  # A year's end. A plan that has ended by then, or has nothing to project,
  # has no figure.
  Row = Data.define(:year, :age, :first, :second) do
    def difference
      second - first if first && second
    end
  end

  attr_reader :first, :second, :as_of

  def initialize(first, second, balance_sheet:, as_of:)
    @as_of = as_of
    @first, @second = [ first, second ].map { |plan| side(plan, balance_sheet) }
  end

  # Whether the second plan is a What If of the first that tries another tax
  # strategy.
  def trial?
    second.plan.what_if_of_id == first.plan.id && second.plan.strategy_settings != second.plan.saved_strategy_settings(as_of: as_of)
  end

  def difference(figure)
    a, b = first.public_send(figure), second.public_send(figure)
    b - a if a && b
  end

  def rows
    @rows ||= begin
      totals = [ first, second ].map { |side| side.net_worth ? side.net_worth.rows.to_h { |row| [ row.year, row.total ] } : {} }
      birth_year = first.plan.birth_year
      totals.flat_map(&:keys).uniq.sort.map do |year|
        Row.new(year: year, age: year - birth_year, first: totals.first[year], second: totals.second[year])
      end
    end
  end

  private
    def side(plan, balance_sheet)
      outlook = RetirementPlan::Outlook.new(plan, as_of: as_of)
      Side.new(plan: plan, outlook: outlook, simulation: outlook.simulation || nil, net_worth: outlook.net_worth(balance_sheet: balance_sheet),
               estate: outlook.estate(balance_sheet: balance_sheet))
    end
end
