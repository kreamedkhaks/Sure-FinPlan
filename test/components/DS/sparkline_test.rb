require "test_helper"

class DS::SparklineTest < ViewComponent::TestCase
  SERIES = (1..3).map { |month| [ Date.new(2026, month, 1), month * 100 ] }.freeze

  test "marks its points and months, and a plain one only draws the line" do
    render_inline DS::Sparkline.new(series: SERIES, aria_label: "Contributions")
    assert_selector "svg[aria-label=Contributions] text", text: "Mar"

    render_inline DS::Sparkline.new(series: [ [ 2026, 0 ], [ 2027, 50 ] ], aria_label: "By year", plain: true)
    assert_selector "svg[aria-label='By year'] polyline"
    assert_no_selector "text"
  end
end
