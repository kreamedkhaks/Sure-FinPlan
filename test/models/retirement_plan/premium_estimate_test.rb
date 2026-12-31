require "test_helper"

class RetirementPlan::PremiumEstimateTest < ActiveSupport::TestCase
  AS_OF = Date.new(2027, 6, 1)

  test "goes by the state's price at 40 and the age" do
    price = marketplace(birth_year: 1987, tax_state: "OH")
    assert_equal [ 603, 1 ], [ price.monthly, price.people ]

    assert_equal (603 * 2.714 / 1.278).round, marketplace(birth_year: 1967, tax_state: "OH").monthly
    assert_equal 703, marketplace(birth_year: 1987).monthly
  end

  test "gets to the price at 64 by growing faster than inflation" do
    price = marketplace(birth_year: 1987, tax_state: "OH")
    assert_in_delta 3.0 / 1.278, (1 + price.growth_rate)**24, 0.03
    assert_equal 0, marketplace(birth_year: 1963, tax_state: "OH").growth_rate
  end

  test "New York charges every age the same" do
    price = marketplace(birth_year: 1967, tax_state: "NY")
    assert_equal [ 1_041, 0 ], [ price.monthly, price.growth_rate ]
  end

  test "counts a partner, but nobody old enough for Medicare" do
    assert_equal [ 1_206, 2 ], marketplace(birth_year: 1987, partner_birth_year: 1987, tax_state: "OH").then { |price| [ price.monthly, price.people ] }
    assert_equal 1, marketplace(birth_year: 1967, partner_birth_year: 1960, tax_state: "OH").people
    assert_nil marketplace(birth_year: 1960)
  end

  test "Medicare is Part B and a drug plan for each" do
    assert_equal [ 251, 1 ], medicare(birth_year: 1960).then { |price| [ price.monthly, price.people ] }
    assert_equal [ 501, 2 ], medicare(birth_year: 1960, partner_birth_year: 1962).then { |price| [ price.monthly, price.people ] }
  end

  test "knows no price without an age, or in another currency" do
    assert_nil marketplace(birth_year: nil)
    assert_nil medicare(birth_year: nil)

    users(:family_admin).family.stubs(:currency).returns("EUR")
    assert_nil marketplace(birth_year: 1987)
  end

  private
    %i[marketplace medicare].each do |kind|
      define_method(kind) do |**attributes|
        plan = RetirementPlan.new(user: users(:family_admin), **attributes)
        RetirementPlan::PremiumEstimate.new(plan, as_of: AS_OF).public_send(kind)
      end
    end
end
