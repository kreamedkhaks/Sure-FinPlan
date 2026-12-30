require "test_helper"

class RetirementPlan::RequiredWithdrawalsTest < ActiveSupport::TestCase
  Required = RetirementPlan::RequiredWithdrawals

  test "they start at 73, or at 75 for anyone born from 1960" do
    assert_equal [ nil, "26.5".to_d ], [ Required.divisor(1959, 2031), Required.divisor(1959, 2032) ]
    assert_equal [ nil, "24.6".to_d ], [ Required.divisor(1960, 2034), Required.divisor(1960, 2035) ]
  end

  test "the share grows with age, up to half from 120 on" do
    assert_equal "12.2".to_d, Required.divisor(1960, 2050)
    assert_equal "6.4".to_d, Required.divisor(1960, 2060)
    assert_equal [ 2, 2 ], [ Required.divisor(1960, 2080), Required.divisor(1960, 2085) ]
  end
end
