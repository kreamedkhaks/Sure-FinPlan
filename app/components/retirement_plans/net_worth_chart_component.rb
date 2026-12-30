# frozen_string_literal: true

# The whole net worth at each year end, in today's money, with what makes it up
# under the pointer. The figures come from a RetirementPlan::NetWorth.
class RetirementPlans::NetWorthChartComponent < ViewComponent::Base
  # @param simulation [RetirementPlan::Simulation] the one the net worth follows
  def initialize(net_worth:, simulation:, markers:, currency:)
    @net_worth = net_worth
    @simulation = simulation
    @markers = markers
    @currency = currency
  end

  def call
    render RetirementPlans::ProjectionChartComponent.new(
      id: "net-worth-chart", simulation: @simulation, markers: @markers, currency: @currency, measure: t("planning.overviews.show.charts.net_worth"),
      amounts: @net_worth.rows.to_h { |row| [ row.year, row.total ] }, breakdown: @net_worth.rows.to_h { |row| [ row.year, breakdown(row) ] },
      plot_height: RetirementPlans::ProjectionChartComponent::LARGE_PLOT_HEIGHT
    )
  end

  private
    # Debts read as what they take off, as in the table of years.
    def breakdown(row)
      RetirementPlans::NetWorthComponent::COLUMNS.filter_map do |column|
        amount = row.public_send(column)
        [ t("retirement_plans.net_worth.columns.#{column}"), column == :debts ? -amount : amount ] unless amount.zero?
      end
    end
end
