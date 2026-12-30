require "test_helper"

class RetirementPlan::LineYearsTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 1, 1)

  setup do
    user = users(:family_admin)
    RetirementPlan.where(user: user).delete_all
    @plan = RetirementPlan.create!(user: user, birth_year: 1986, end_age: 90, retirement_date: Date.new(2046, 1, 1), streams_seeded_on: AS_OF, own_income: true, inflation_rate: 0)
    @pay = line("income", "Salary", 100_000, income_type: "salary", tax_rate: BigDecimal("0.25"), contribution_rate: BigDecimal("0.06"), match_rate: 1, match_up_to: BigDecimal("0.06"), end_anchor: "retirement")
    @pension = line("income", "Pension", 20_000, income_type: "pension", start_year: 2050)
    @gift = line("one_off_income", "Gift", 5_000, start_year: 2030)
    @living = line("expense", "Living", 40_000)
  end

  test "income is as entered, before tax and what the employer adds" do
    assert_equal 100_000, years.amounts_of(@pay).fetch(2026).round(2)
    assert_equal 0, years.amounts_of(@pay).fetch(2046)
    assert_equal 105_000, years.total_in(2030).round(2)
  end

  test "sums the plan, a year in retirement, and says when lines start" do
    assert_equal 20 * 100_000 + 5_000 + 27 * 20_000, years.total.round(2)
    assert_equal (27 * 20_000 / 30.0).round(2), years.average_retired_year.round(2)
    assert_equal 2050, years.first_paid_year([ @pension ])
  end

  test "a line in a currency without a rate counts for nothing" do
    @pension.update_columns(currency: "KZT")
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    @plan.reload

    assert_equal 0, years.amounts_of(@pension).fetch(2050)
  end

  test "groups lines by what they are, in order, without empty groups" do
    groups = RetirementPlan::LineYears.grouped([ @gift, @pension, @pay ], side: :income)
    assert_equal [ [ :work, [ @pay ] ], [ :benefits, [ @pension ] ], [ :windfalls, [ @gift ] ] ], groups

    loan = line("expense", "Loan", 1, source: "seeded_loan")
    tax = line("expense", "Property tax", 1, source: "seeded_home", home_cost: "property_tax")
    assert_equal %i[living home loans], RetirementPlan::LineYears.grouped([ loan, tax, @living ], side: :spending).map(&:first)
  end

  private
    def line(kind, name, amount, **settings)
      @plan.streams.create!(kind: kind, name: name, annual_amount: amount, valued_on: AS_OF, **settings)
    end

    def years
      RetirementPlan::LineYears.new([ @pay, @pension, @gift ], simulation: @plan.simulation(as_of: AS_OF))
    end
end
