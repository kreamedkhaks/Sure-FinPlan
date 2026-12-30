require "test_helper"

class RetirementPlan::EstateTest < ActiveSupport::TestCase
  test "each part comes off what is owned" do
    estate = estate(savings: 1_000_000, untaxed: 400_000, gain: 200_000, property: 500_000, other: 20_000, debts: 100_000)

    assert_equal 1_520_000, estate.gross
    assert_equal 100_000, estate.heirs_income_tax
    assert_equal 0, estate.heirs_gains_tax
    assert_equal 30_000, estate.selling_costs
    assert_equal 15_200, estate.admin_costs
    assert_equal 0, estate.federal_tax
    assert_equal 1_520_000 - 100_000 - 100_000 - 30_000 - 15_200, estate.net
    assert_equal estate.net, estate.to_heirs
  end

  test "gains are taxed without a stepped-up basis" do
    assert_equal 30_000, estate(savings: 1_000_000, gain: 200_000, stepped_up_basis: false).heirs_gains_tax
  end

  test "federal tax is on what is above the exemption, after debts and charity" do
    big = { savings: 20_000_000, debts: 1_000_000, exemption: 15_000_000 }

    assert_equal 1_600_000, estate(**big).federal_tax
    assert_equal 800_000, estate(**big, charity_rate: "0.1").federal_tax
    assert_equal 0, estate(**big, exemption: nil).federal_tax
  end

  test "charity is given the untaxed accounts first, then property, and stays in what is kept" do
    small = estate(savings: 400_000, untaxed: 200_000, property: 600_000, charity_rate: "0.1")
    assert_equal [ 100_000, 25_000, 36_000 ], [ small.charity, small.heirs_income_tax, small.selling_costs ]
    assert_equal small.net - 100_000, small.to_heirs

    large = estate(savings: 400_000, untaxed: 200_000, property: 600_000, charity_rate: "0.5")
    assert_equal [ 0, 18_000 ], [ large.heirs_income_tax, large.selling_costs ]
  end

  test "savings that ran out leave nothing, and debts can be more than is left" do
    broke = estate(savings: -50_000, untaxed: 10, debts: 20_000)

    assert_equal [ 0, 0, -20_000 ], [ broke.gross, broke.heirs_income_tax, broke.net ]
  end

  private
    def estate(exemption: 15_480_000, charity_rate: "0", stepped_up_basis: true, **amounts)
      terms = RetirementPlan::Estate::Terms.new(heirs_tax_rate: "0.25".to_d, stepped_up_basis: stepped_up_basis, selling_rate: "0.06".to_d,
                                                admin_rate: "0.01".to_d, charity_rate: charity_rate.to_d, exemption: exemption)
      RetirementPlan::Estate.new(terms: terms, **amounts)
    end
end
