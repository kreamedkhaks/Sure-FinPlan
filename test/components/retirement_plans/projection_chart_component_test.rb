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

  test "says nothing about the money running out" do
    simulation = simulate(spending: 200_000)
    assert simulation.depletion_year, "the fixture must run out of money"

    render_chart(simulation, markers: RetirementPlans::Marker.all(simulation: simulation, milestones: [], fi_number: nil))

    assert_selector "[data-chart-marker]", count: 1
    assert_selector "[data-chart-marker='retirement']"
    assert_no_text(/runs? out/i)
  end

  test "badges in the same year stand clear of each other" do
    markers = %w[fi_25 fi_50].map { |key| marker(key, 2030) }
    chart = render_chart(simulate, markers: markers)

    bottoms = chart.badges.map(&:bottom)
    assert_operator (bottoms.first - bottoms.last).abs, :>=, RetirementPlans::ProjectionChartComponent::BADGE
  end

  test "with a measure, columns and figures are what the parts add up to" do
    simulation = simulate
    part = RetirementPlans::ProjectionChartComponent::Part.new(name: "Pay", color: "red", opacity: 1, amounts: simulation.rows.to_h { |row| [ row.year, row.year < 2036 ? 50_000 : 0 ] })
    chart = render_chart(simulation, parts: [ part ], measure: "Income")

    assert_equal 50_000, chart.value(simulation.rows.first)
    assert_equal 0, chart.height(simulation.rows.last)
    assert_selector "[data-chart-part]", count: simulation.rows.count { |row| row.year < 2036 }
    assert_selector "[role='img'][aria-label^='Income by age: $50']"
  end

  test "a marker outside the plan's years has no badge" do
    render_chart(simulate, markers: [ marker("fi_100", nil), marker("fi_25", 2030) ])

    assert_selector "[data-chart-marker]", count: 1
    assert_selector "[data-chart-marker='fi_25']"
  end

  test "shades each year's range, and the axis makes room for it" do
    simulation = simulate
    high = simulation.rows.map { |row| row.end_value_real * 3 }
    render_chart(simulation, range: { low: simulation.rows.map { |row| row.end_value_real / 2 }, high: high })

    assert_selector "[data-chart-range]", count: simulation.rows.size
    assert_selector "[data-chart-legend]", text: I18n.t("retirement_plans.planner.legend.range_hint")
    tops = page.all("[data-chart-range]").map { |span| span[:style].scan(/(?:bottom|height): ([\d.]+)px/).flatten.sum(&:to_f) }
    assert_operator tops.max, :<=, RetirementPlans::ProjectionChartComponent::PLOT_HEIGHT + 0.2
  end

  test "marks another plan's portfolio in the years both plans have" do
    render_chart(simulate, compared: simulate(contribution: 80_000, end_age: 85), compared_name: "Earlier")

    assert_selector "[data-chart-compared]", count: 85 - 41 + 1
    assert_no_selector "[data-year='2075'] [data-chart-compared]"
    assert_selector "[data-chart-legend]", text: "Earlier"
  end

  test "without either there is no legend" do
    render_chart(simulate)

    assert_no_selector "[data-chart-legend], [data-chart-range], [data-chart-compared]"
  end

  test "a plan with nothing in it still draws" do
    render_chart(simulate(assets: 0, contribution: 0))

    assert_selector "[data-year]", count: 50
  end

  private
    def simulate(assets: 420_000, contribution: 36_000, spending: 42_000, end_age: 90)
      RetirementPlan::Simulation.new(
        as_of: Date.new(2026, 11, 23), current_assets: assets, annual_contribution: contribution,
        expected_annual_return: BigDecimal("0.06"), inflation_rate: BigDecimal("0.03"),
        streams: [ RetirementPlan::Simulation::Stream.new(kind: "expense", annual_amount: spending, seeded: true) ],
        retirement_year: 2036, birth_year: 1985, end_age: end_age
      )
    end

    def marker(key, year)
      RetirementPlans::Marker.new(key: key, kind: :milestone, year: year, age: year && year - 1985)
    end

    def render_chart(simulation, markers: [], **options)
      RetirementPlans::ProjectionChartComponent.new(simulation: simulation, markers: markers, currency: "USD", id: "chart", **options).tap { |chart| render_inline(chart) }
    end
end
