require "test_helper"

class RetirementPlan::HealthCostsTest < ActiveSupport::TestCase
  Coverage = RetirementPlan::HealthCosts::Coverage
  Income = RetirementPlan::Taxes::Income
  Person = RetirementPlan::Taxes::Person

  test "marketplace insurance costs a share of income, and the subsidy pays the rest" do
    # 250% of one person's poverty level, where the share is 8.66%.
    assert_in_delta 12_000 - 39_900 * 0.0866, subsidy(39_900), 1
    assert_equal 0, subsidy(39_900, premium: 3_000), "costs less than the share"
  end

  test "the subsidy ends above four times the poverty level" do
    limit = 15_960 * 4

    assert_in_delta 12_000 - limit * 0.1022, subsidy(limit), 1
    assert_equal 0, subsidy(limit + 100)
  end

  test "the subsidy starts at the poverty level, or where the state's Medicaid ends" do
    assert_equal [ 0, 0 ], [ subsidy(15_900), subsidy(15_900, state: "TX") ]
    assert_operator subsidy(16_000, state: "TX"), :>, 11_000
    assert_equal 0, subsidy(15_960 * 1.37, state: "NY")
    assert_operator subsidy(15_960 * 1.39, state: "NY"), :>, 11_000
  end

  test "a larger household can earn more, and Alaska's level is higher" do
    assert_equal 0, subsidy(70_000)
    assert_operator subsidy(70_000, household_size: 2), :>, 4_000
    assert_operator subsidy(70_000, state: "AK"), :>, 4_000
  end

  test "Social Security that isn't taxed counts for the subsidy" do
    income = Income.new(withdrawals: 60_000, people: [ Person.new(social_security: 20_000) ])

    assert_equal 0, costs.bill(2027, income, marketplace).subsidy
  end

  test "a part of a year pays that part of the share" do
    half = Coverage.new(premium: 6_000, insured: 0.5, medicare: 0, medicare_ahead: false)
    assert_in_delta 6_000 - 39_900 * 0.0866 / 2, costs.bill(2027, withdrawal(39_900), half).subsidy, 1
  end

  test "limits grow with inflation" do
    income = withdrawal(15_960 * 4 + 1_000)

    assert_equal 0, costs(inflation_rate: 0.03).bill(2027, income, marketplace).subsidy
    assert_operator costs(inflation_rate: 0.03).bill(2028, income, marketplace).subsidy, :>, 0
  end

  test "Medicare adds a surcharge above each limit, for the income of two years before" do
    assert_equal 0, surcharge(before: 112_000, now: 300_000)
    assert_in_delta 99.10 * 12, surcharge(before: 113_000, now: 0), 0.01
    assert_in_delta 249.10 * 12, surcharge(before: 150_000, now: 0), 0.01
    assert_in_delta 598.80 * 12, surcharge(before: 600_000, now: 0), 0.01
    assert_in_delta 99.10 * 12, surcharge(before: nil, now: 113_000), 0.01
  end

  test "a couple has limits of its own, and pays for each one old enough" do
    both, one = [ 1957, 1957 ], [ 1957, 1970 ]

    assert_equal 0, surcharge(before: 200_000, now: 0, birth_years: both, joint: true)
    assert_in_delta 2 * 99.10 * 12, surcharge(before: 230_000, now: 0, birth_years: both, joint: true), 0.01
    assert_in_delta 99.10 * 12, surcharge(before: 230_000, now: 0, birth_years: one, joint: true), 0.01
  end

  test "a strategy's limits leave the room up to them, where they matter" do
    subsidy = strategy(subsidy_limit: 400)
    surcharge = strategy(surcharge_tier: 0)

    assert_in_delta 15_960 * 4 - 20_000, costs.room(2027, withdrawal(20_000), marketplace, subsidy), 1
    assert_equal Float::INFINITY, costs.room(2027, withdrawal(20_000), marketplace, surcharge)
    assert_in_delta 112_000 - 20_000, costs.room(2027, withdrawal(20_000), marketplace(medicare_ahead: true), surcharge), 1
    assert_in_delta 15_960 * 4 - 20_000, costs.room(2027, withdrawal(20_000), marketplace(medicare_ahead: true), strategy(subsidy_limit: 400, surcharge_tier: 0)), 1
    assert_operator costs.room(2027, withdrawal(70_000), marketplace, subsidy), :<=, 0
  end

  test "every state has a price for its insurance" do
    states = RetirementPlan::Taxes::Tables.states.map { |state| state.last.to_sym }
    assert_empty states - RetirementPlan::HealthCosts::MARKETPLACE[:benchmark].keys
  end

  private
    def costs(birth_years: [ 1967 ], joint: false, inflation_rate: 0, state: nil, **options)
      RetirementPlan::HealthCosts.new(taxes: RetirementPlan::Taxes.new(birth_years: birth_years, joint: joint, inflation_rate: inflation_rate, state: state), inflation_rate: inflation_rate, **options)
    end

    def withdrawal(amount)
      Income.new(withdrawals: amount)
    end

    def marketplace(premium: 12_000, medicare_ahead: false)
      Coverage.new(premium: premium, insured: 1, medicare: 0, medicare_ahead: medicare_ahead)
    end

    def subsidy(income, premium: 12_000, **options)
      costs(**options).bill(2027, withdrawal(income), marketplace(premium: premium)).subsidy
    end

    def surcharge(before:, now:, birth_years: [ 1957 ], joint: false)
      taxes = RetirementPlan::Taxes.new(birth_years: birth_years, joint: joint)
      medicare = Coverage.new(premium: 0, insured: 0, medicare: 1, medicare_ahead: true)
      costs(birth_years: birth_years, joint: joint).bill(2027, withdrawal(now), medicare, before: before && taxes.returned(2025, withdrawal(before))).surcharge
    end

    def strategy(**limits)
      RetirementPlan::TaxStrategy.new(bracket: 24, convert: true, **limits)
    end
end
