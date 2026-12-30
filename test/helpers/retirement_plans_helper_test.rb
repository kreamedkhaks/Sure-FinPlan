require "test_helper"

class RetirementPlansHelperTest < ActionView::TestCase
  test "a line says the months it runs from and to, where it has them" do
    line = ->(**attributes) { RetirementPlan::Stream.new(kind: "expense", **attributes) }

    assert_includes retirement_stream_timing(line.(start_year: 2030, start_month: 9, end_year: 2034)), "Sep 2030"
    assert_includes retirement_stream_timing(line.(start_year: 2030, start_month: 9, end_year: 2034)), "2034"
    assert_equal "once, May 2031", retirement_stream_timing(line.(kind: "one_off", start_year: 2031, start_month: 5))
  end
end
