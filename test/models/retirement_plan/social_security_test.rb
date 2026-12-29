require "test_helper"

class RetirementPlan::SocialSecurityTest < ActiveSupport::TestCase
  test "replaces less of each further band of pay" do
    assert_equal 900, benefit(12_000)
    # 90% of 1,340 and 32% of the 3,660 above it.
    assert_in_delta 2_377.2, benefit(60_000), 0.01
    assert_in_delta 90 * 13.4 + 0.32 * 6_737 + 0.15 * 1_923, benefit(120_000), 0.01
  end

  test "counts pay only up to the limit" do
    assert_equal benefit(192_300), benefit(500_000)
    assert_equal 0, benefit(0)
  end

  test "pays less before the full age and more after it" do
    shares = { 62 => 0.7, 63 => 0.75, 64 => 0.8, 65 => 0.8667, 67 => 1, 68 => 1.08, 70 => 1.24, 75 => 1.24 }

    shares.each { |age, share| assert_in_delta share, RetirementPlan::SocialSecurity.share_at(age), 0.0001, "claimed at #{age}" }
  end

  private
    def benefit(pay)
      RetirementPlan::SocialSecurity.full_benefit(pay)
    end
end
