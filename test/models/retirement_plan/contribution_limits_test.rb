require "test_helper"

class RetirementPlan::ContributionLimitsTest < ActiveSupport::TestCase
  YEAR = RetirementPlan::ContributionLimits::YEAR

  test "a limit rises with age, and with inflation after its table's year" do
    limits = limits_for(YEAR - 40, inflation_rate: 0.02)

    assert_equal [ 25_500, 0 ], [ limits.amount(:workplace, :employee, YEAR), limits.catch_up(:workplace, 0, YEAR) ]
    assert_equal 25_500, limits.amount(:workplace, :employee, YEAR - 1)
    assert_in_delta 25_500 * 1.02**10, limits.amount(:workplace, :employee, YEAR + 10), 0.01
    { 49 => 0, 50 => 8_500, 60 => 11_750, 63 => 11_750, 64 => 8_500 }.each do |age, amount|
      assert_equal amount, limits_for(YEAR - age).catch_up(:workplace, 0, YEAR), "at #{age}"
    end
  end

  test "accounts of one kind share a person's limit, and each person has their own" do
    left = limits_for(YEAR - 40, YEAR - 40).in_year(YEAR)

    assert_equal 20_000, left.take(contribution(account_id: "a"), own: 20_000, employer: 0).own
    assert_equal 5_500, left.take(contribution(account_id: "b"), own: 20_000, employer: 0).own
    assert_equal 20_000, left.take(contribution(account_id: "c", earner: 1), own: 20_000, employer: 0).own
    assert_equal 7_500, left.take(contribution(account_id: "d", rule: :ira), own: 20_000, employer: 0).own
  end

  test "the employer's part counts towards the total, and what is over the usual limit is catch-up" do
    allowed = limits_for(YEAR - 55).in_year(YEAR).take(contribution, own: 50_000, employer: 60_000)

    assert_equal [ 34_000, 8_500, 49_500 ], [ allowed.own, allowed.catch_up, allowed.employer ]
  end

  test "an HSA has one limit for both parts, and a higher one for a family" do
    hsa = contribution(rule: :hsa)
    allowed = limits_for(YEAR - 40).in_year(YEAR).take(hsa, own: 4_000, employer: 2_000)
    assert_equal [ 4_000, 500 ], [ allowed.own, allowed.employer ]

    family = RetirementPlan::ContributionLimits.new(birth_years: [ YEAR - 40, YEAR - 40 ], family: true).in_year(YEAR)
    assert_equal 6_000, family.take(hsa, own: 6_000, employer: 0).own
    assert_equal 3_000, family.take(contribution(rule: :hsa, earner: 1), own: 6_000, employer: 0).own
  end

  test "a limit of one's own is in today's money, and part of a year has its part of it" do
    own = contribution(rule: nil, yearly_limit: 10_000)
    allowed = limits_for(YEAR - 40).in_year(YEAR + 5, share: 0.5.to_d, prices: 1.2.to_d).take(own, own: 5_000, employer: 5_000)

    assert_equal [ 5_000, 1_000 ], [ allowed.own, allowed.employer ]
  end

  private
    def limits_for(*birth_years, inflation_rate: 0)
      RetirementPlan::ContributionLimits.new(birth_years: birth_years, inflation_rate: inflation_rate)
    end

    def contribution(rule: :workplace, **attributes)
      RetirementPlan::Simulation::Contribution.new(own: 0, rule: rule, **attributes)
    end
end
