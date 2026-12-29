require "test_helper"

class RetirementPlans::ProjectionChartComponentTest < ViewComponent::TestCase
  test "draws a column a year, paler once retired, with the figures for its tooltip" do
    simulation = simulate
    render_chart(simulation)

    assert_selector "[data-projection-chart-target='column']", count: 90 - 41 + 1
    assert_selector "[data-year='2035'] > .bg-planning"
    assert_selector "[data-year='2036'] > .bg-planning\\/55"
    assert_includes rendered_content, Money.new(simulation.rows[10].end_value_real, "USD").format(precision: 0)
  end

  test "no column is taller than the plot" do
    render_chart(simulate)

    heights = page.all("[data-year] > div").map { |bar| bar[:style][/height: ([\d.]+)px/, 1].to_f }
    assert_operator heights.max, :<=, RetirementPlans::ProjectionChartComponent::PLOT_HEIGHT
    assert_operator heights.max, :>, RetirementPlans::ProjectionChartComponent::PLOT_HEIGHT / 2
  end

  test "the years after the money runs out are hatched" do
    simulation = simulate(spending: 200_000)
    render_chart(simulation)

    assert simulation.depletion_year, "the fixture must run out of money"
    assert_selector "[data-chart-depleted]", text: I18n.t("retirement_plans.planner.runs_out_at", age: simulation.depletion_age)
  end

  test "nothing is hatched while the money lasts" do
    render_chart(simulate(spending: 1))

    assert_no_selector "[data-chart-depleted]"
  end

  test "badges in the same year stand clear of each other" do
    markers = %w[fi_25 fi_50].map { |key| marker(key, 2030) }
    chart = render_chart(simulate, markers: markers)

    bottoms = chart.badges.map(&:bottom)
    assert_operator (bottoms.first - bottoms.last).abs, :>=, RetirementPlans::ProjectionChartComponent::BADGE
  end

  test "a marker outside the plan's years has no badge" do
    render_chart(simulate, markers: [ marker("fi_100", nil), marker("fi_25", 2030) ])

    assert_selector "[data-chart-marker]", count: 1
    assert_selector "[data-chart-marker='fi_25']"
  end

  test "a plan with nothing in it still draws" do
    render_chart(simulate(assets: 0, contribution: 0))

    assert_selector "[data-year]", count: 50
  end

  private
    def simulate(assets: 420_000, contribution: 36_000, spending: 42_000)
      RetirementPlan::Simulation.new(
        as_of: Date.new(2026, 11, 23), current_assets: assets, annual_contribution: contribution,
        expected_annual_return: BigDecimal("0.06"), inflation_rate: BigDecimal("0.03"),
        streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: spending, seeded: true) ],
        retirement_year: 2036, birth_year: 1985, end_age: 90
      )
    end

    def marker(key, year)
      RetirementPlans::Marker.new(key: key, kind: :milestone, year: year, age: year && year - 1985)
    end

    def render_chart(simulation, markers: [])
      RetirementPlans::ProjectionChartComponent.new(simulation: simulation, markers: markers, currency: "USD", id: "chart").tap { |chart| render_inline(chart) }
    end
end
