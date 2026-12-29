require "test_helper"

class DS::SegmentedBarTest < ViewComponent::TestCase
  SEGMENTS = [ { label: "Cash", weight: 75.4, color: "red" }, { label: "Crypto", weight: 24.6, color: "blue" } ].freeze

  test "draws each part and names it with its share" do
    render_inline(DS::SegmentedBar.new(segments: SEGMENTS))

    assert_selector "[aria-hidden='true'] > div[style*='width: 75.4%'][style*='red']"
    assert_text(/Cash\s+75%/)
    assert_text(/Crypto\s+25%/)
  end

  test "a negative part has no width" do
    render_inline(DS::SegmentedBar.new(segments: SEGMENTS + [ { label: "Overdrawn", weight: -3, color: "gray" } ]))

    assert_selector "[aria-hidden='true'] > div", count: 2
    assert_text "Overdrawn"
  end

  test "the legend can be left to the caller" do
    render_inline(DS::SegmentedBar.new(segments: SEGMENTS, legend: false))

    assert_no_text "Cash"
  end

  test "a track shows the rest of the bar" do
    render_inline(DS::SegmentedBar.new(segments: SEGMENTS.first(1), track: true))

    assert_selector "[aria-hidden='true'].bg-container-inset"
  end
end
