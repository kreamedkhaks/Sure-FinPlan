require "test_helper"

# Pay of 100,000 and spending of 70,000, of which 12,000 repays loans.
class RetirementPlan::SavingsTest < ActiveSupport::TestCase
  Repayment = RetirementPlan::Savings::Repayment
  PartTime = RetirementPlan::Savings::PartTime

  test "nothing changes without a raise, a part-time stretch or a tracked loan that ends" do
    assert_not savings.changes?
    assert_not savings(repayments: [ Repayment.new(annual_amount: 5_000, end_year: 2030) ], loan_payments: 0).changes?
    assert savings(repayments: [ Repayment.new(annual_amount: 5_000, end_year: 2030) ]).changes?
    assert savings(pay_growth_rate: "0.01").changes?
    assert_not savings(pay_growth_rate: "0.01", annual_income: 0).changes?
  end

  test "a raise is saved whole while spending keeps to inflation" do
    assert_equal 30_000, saved(savings)
    assert_equal 110_000 - 71_400, saved(savings, inflation: "1.02", pay_growth: "1.1")
  end

  test "with a savings rate set, that share of the year's pay is saved" do
    assert_equal 22_000, saved(savings(savings_rate: "0.2"), inflation: "1.02", pay_growth: "1.1")
    assert_equal 10_000, saved(savings(savings_rate: "0.2", part_time: half(2030, 2032)), year: 2031)
  end

  test "a part-time year loses its pay from the savings, below zero when spending is not covered" do
    plan = savings(part_time: half(2030, 2032))

    assert_equal [ 30_000, -20_000, -20_000, 30_000 ], [ 2029, 2030, 2032, 2033 ].map { |year| saved(plan, year: year) }
  end

  test "spending over full pay is not drawn, only the pay a part-time year loses" do
    plan = savings(annual_expenses: 120_000, part_time: half(2030, 2030))

    assert_equal [ 0, -50_000 ], [ 2029, 2030 ].map { |year| saved(plan, year: year) }
  end

  test "a loan's repayment is saved from the year after its last, up to the payments tracked" do
    plan = savings(repayments: [ Repayment.new(annual_amount: 5_000, end_year: 2028), Repayment.new(annual_amount: 9_000, end_year: 2033) ])

    assert_equal [ 30_000, 35_000, 42_000 ], [ 2028, 2029, 2034 ].map { |year| saved(plan, year: year) }
  end

  test "another savings rate at today's pay saves that share of it" do
    assert_equal 40_000, saved(savings.at_rate(BigDecimal("0.4")))
    assert_equal 40_000, saved(savings(savings_rate: "0.2").at_rate(BigDecimal("0.4")))
  end

  private
    def savings(**options)
      RetirementPlan::Savings.new(annual_income: 100_000, annual_expenses: 70_000, loan_payments: 12_000, **options)
    end

    def half(from, to)
      PartTime.new(share: BigDecimal("0.5"), from: from, to: to)
    end

    def saved(savings, year: 2027, inflation: "1", pay_growth: "1")
      savings.in_year(year, inflation: BigDecimal(inflation), pay_growth: BigDecimal(pay_growth))
    end
end
