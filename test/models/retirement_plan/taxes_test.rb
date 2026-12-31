require "test_helper"

class RetirementPlan::TaxesTest < ActiveSupport::TestCase
  Tables = RetirementPlan::Taxes::Tables

  test "adds federal and payroll tax on pay" do
    bill = bill(pay: 64_000)

    # 47,400 taxable: 1,280 in the first bracket and 34,600 at 12%.
    assert_equal 1_280 + 4_152, bill.federal
    assert_equal 4_896, bill.payroll
    assert_equal [ 0, 0 ], [ bill.state, bill.local ]
  end

  test "pay put into a workplace plan owes only payroll tax" do
    bill = bill(pay: 64_000, untaxed_pay: 6_400)

    assert_equal 1_280 + (41_000 - 12_800) * 0.12.to_d, bill.federal
    assert_equal 4_896, bill.payroll
  end

  test "stops the Social Security part at its limit and adds to Medicare on high pay" do
    assert_equal (192_300 * 0.062 + 300_000 * 0.0145 + 100_000 * 0.009).round(2).to_d, bill(pay: 300_000).payroll
  end

  test "the self-employed owe both parts and take half off their income" do
    bill = bill(self_employment: 100_000)

    assert_equal 14_129.55.to_d, bill.payroll
    taxable = 100_000 - 14_129.55 / 2 - 16_600
    assert_in_delta 1_280 + (52_025 - 12_800) * 0.12 + (taxable - 52_025) * 0.22, bill.federal, 0.01
  end

  test "a married couple is taxed together and others apart" do
    people = [ person(pay: 180_000), person(pay: 20_000) ]
    together = taxes(birth_years: [ 1980, 1980 ], joint: true).bill(2027, income(people))
    apart = taxes(birth_years: [ 1980, 1980 ]).bill(2027, income(people))

    assert_operator together.federal, :<, apart.federal
    assert_equal together.payroll, apart.payroll
    assert_equal bill(pay: 180_000) + bill(pay: 20_000), apart
  end

  test "Social Security is taxed by half and then by 85%" do
    assert_equal 0, bill(social_security: 30_000, birth_year: 1950, year: 2030).federal

    # Combined income of 40,000: 4,500 at half and 6,000 at 85%, so 9,600 of the
    # 20,000 is income with the pension's 30,000.
    bill = bill(social_security: 20_000, pension: 30_000, birth_year: 1950, year: 2030)
    assert_equal ((39_600 - 18_700 - 12_800) * 0.12 + 1_280).round(2).to_d, bill.federal

    # At most 85%, however high the rest.
    more = bill(social_security: 20_000, pension: 200_000, birth_year: 1950, year: 2030).federal
    assert_equal bill(pension: 217_000, birth_year: 1950, year: 2030).federal, more
  end

  test "the deduction for older people ends after 2028 and shrinks with income" do
    earlier, later = [ 2028, 2029 ].map { |year| bill(pension: 60_000, birth_year: 1950, year: year).federal }
    assert_equal 6_000 * 0.12, later - earlier

    assert_equal 0, bill(pension: 175_000, birth_year: 1950, year: 2029).federal - bill(pension: 175_000, birth_year: 1950, year: 2028).federal
  end

  test "gains start above other income, with a rate of their own" do
    assert_equal 0, bill(gains: 60_000).federal
    # 67,650 fits under the 0% limit with the deduction.
    assert_equal ((80_000 - 67_650) * 0.15).round(2).to_d, bill(gains: 80_000).federal

    pay = bill(pay: 100_000).federal
    assert_equal pay + 1_500, bill(pay: 100_000, gains: 10_000).federal
    # 3.8% on what takes it over 200,000.
    assert_equal bill(pay: 195_000).federal + 3_000 + 570, bill(pay: 195_000, gains: 20_000).federal
  end

  test "what comes out of a 401(k) is income without payroll tax" do
    bill = bill(withdrawals: 64_000)

    assert_equal [ bill(pay: 64_000).federal, 0 ], [ bill.federal, bill.payroll ]
  end

  test "brackets rise with inflation, and the amounts fixed in law don't" do
    now, later = [ 2027, 2047 ].map { |year| taxes(inflation_rate: 0.03, birth_years: [ 2000 ]).bill(year, income([ person(pay: 64_000 * 1.03**(year - 2027)) ])) }
    assert_in_delta now.total * 1.03**20, later.total, 0.05

    kept_up = ->(year) { taxes(inflation_rate: 0.03, birth_years: [ 1940 ]).bill(year, income([ person(social_security: 30_000 * 1.03**(year - 2030), pension: 20_000 * 1.03**(year - 2030)) ])).federal }
    assert_operator kept_up.(2050), :>, kept_up.(2030) * 1.03**20
  end

  test "each state goes by its own rules for retirement" do
    retired = { withdrawals: 50_000, birth_year: 1950, year: 2030 }

    assert_operator bill(state: "CA", **retired).state, :>, 500
    assert_equal 0, bill(state: "IL", **retired).state
    assert_equal 0, bill(state: "PA", **retired).state
    assert_operator bill(state: "PA", **retired, birth_year: 1980).state, :>, 1_500
    assert_equal 0, bill(state: "TX", **retired).state
    assert_operator bill(state: "GA", withdrawals: 120_000, birth_year: 1950, year: 2030).state, :<, bill(state: "GA", withdrawals: 120_000, birth_year: 1980, year: 2030).state
  end

  test "one partner can't use what the other leaves unused of a state's exclusion" do
    owed = ->(state, theirs) { taxes(birth_years: [ 1950, 1952 ], joint: true, state: state).bill(2027, income([ person, person ], withdrawals: 100_000, partner_withdrawals: theirs)).state }

    assert_in_delta 20_000 * 0.053, owed.("NY", 100_000) - owed.("NY", 50_000), 0.01
    assert_equal owed.("NY", 100_000), owed.("NY", 0)
    # New Jersey and Michigan have one amount for the two.
    assert_equal [ 0, 0 ], [ owed.("NJ", 100_000), owed.("MI", 100_000) ]
  end

  test "Michigan's amount for a couple is for the two together" do
    owed = ->(joint, amount) { taxes(birth_years: [ 1950, 1952 ].first(joint ? 2 : 1), joint: joint, state: "MI").bill(2026, income([ person, person ].first(joint ? 2 : 1), withdrawals: amount, partner_withdrawals: 0)).state }

    assert_in_delta 10_000 * 0.0425, owed.(true, 131_794 + 11_800 + 10_000), 0.01
    assert_in_delta 10_000 * 0.0425, owed.(false, 65_897 + 5_900 + 10_000), 0.01
  end

  test "Georgia leaves gains out of retirement income as well" do
    assert_equal 0, bill(state: "GA", gains: 60_000, birth_year: 1950).state
    assert_operator bill(state: "GA", gains: 60_000, birth_year: 1980).state, :>, 2_000
    assert_operator bill(state: "NY", gains: 60_000, birth_year: 1950).state, :>, 2_000
  end

  test "New Jersey leaves out only a share of retirement income above 100,000" do
    owed = ->(amount, **others) { bill(state: "NJ", withdrawals: amount, birth_year: 1950, **others).state }

    assert_in_delta bill(state: "NJ", other: 110_000 * 0.625).state, owed.(110_000), 0.01
    assert_in_delta bill(state: "NJ", other: 140_000 * 0.8125).state, owed.(140_000), 0.01
    assert_equal bill(state: "NJ", other: 160_000).state, owed.(160_000)
    assert_equal owed.(90_000), owed.(90_000, social_security: 40_000), "Social Security doesn't count"
  end

  test "Oregon takes off federal tax up to a limit, and none of it from a high income" do
    owed = ->(pay) { bill(state: "OR", pay: pay, year: 2026).state }
    rate = ->(from, to) { (owed.(to) - owed.(from)) / (to - from) }

    assert_in_delta 0.0875, rate.(101_000, 111_000), 0.0001
    assert_in_delta 0.099, rate.(160_000, 170_000), 0.0001
    taxable = 100_000 - 2_910 - 8_750
    assert_in_delta 263 + 0.0875, owed.(100_001) - owed.(100_000), 0.05
    assert_in_delta 4_550 * 0.0475 + 6_850 * 0.0675 + (taxable - 11_400) * 0.0875 - 263, owed.(100_000), 0.01
  end

  test "California's credit and Oregon's deduction are larger from 65" do
    older = ->(state) { bill(state: state, other: 110_000, birth_year: 1980, year: 2026).state - bill(state: state, other: 110_000, birth_year: 1950, year: 2026).state }

    assert_in_delta 158, older.("CA"), 0.01
    assert_in_delta 1_200 * 0.0875, older.("OR"), 0.01
  end

  test "a state's rate changes that are already law count from their year" do
    rate = ->(state, year) { ((bill(state: state, pay: 210_000, year: year).state - bill(state: state, pay: 200_000, year: year).state) / 100).to_f }

    assert_equal [ 3.99, 3.49, 3.49, 3.24, 2.99, 2.99 ], [ 2026, 2027, 2029, 2030, 2033, 2050 ].map { |year| rate.("NC", year).round(2) }
    assert_equal [ 5.9, 5.8 ], [ 2026, 2027 ].map { |year| rate.("NY", year).round(2) }
  end

  test "a state's brackets and deduction rise with inflation only where its law says so" do
    grown = ->(state) do
      taxes = taxes(inflation_rate: 0.03, birth_years: [ 2000 ], state: state)
      now, later = [ 2033, 2053 ].map { |year| taxes.bill(year, income([ person(pay: 60_000 * 1.03**(year - 2033)) ])).state }
      later / (now * 1.03**20)
    end

    assert_in_delta 1, grown.("CA"), 0.001
    assert_in_delta 1, grown.("MT"), 0.001
    # Oregon's highest bracket stays where it is.
    oregon = taxes(inflation_rate: 0.03, birth_years: [ 2000 ], state: "OR")
    more = [ 150_000, 160_000 ].map { |pay| oregon.bill(2050, income([ person(pay: pay) ])).state }
    assert_in_delta 0.099, (more.last - more.first) / 10_000, 0.0001
    %w[NY NJ VA NC].each { |state| assert_operator grown.(state), :>, 1.05, state }
  end

  test "most states leave Social Security alone, and some only tax it over an income" do
    retired = { social_security: 30_000, pension: 70_000, birth_year: 1950, year: 2030 }

    assert_equal bill(state: "CA", pension: 70_000, birth_year: 1950, year: 2030).state, bill(state: "CA", **retired).state
    assert_operator bill(state: "MT", **retired).state, :>, bill(state: "MT", pension: 70_000, birth_year: 1950, year: 2030).state
    assert_equal bill(state: "NM", pension: 70_000, birth_year: 1950, year: 2030).state, bill(state: "NM", **retired).state
  end

  test "states tax gains in full, in part, at most at a rate or not at all" do
    more = ->(state) { bill(state: state, pay: 200_000, gains: 100_000).state - bill(state: state, pay: 200_000).state }

    assert_in_delta 100_000 * 0.0307, more.("PA"), 0.01
    assert_in_delta 75_000 * 0.025, more.("AZ"), 0.01
    assert_in_delta 100_000 * 0.041, more.("MT"), 0.01
    assert_equal 0, more.("MO")
    assert_equal 0, more.("WA")
    assert_in_delta (300_000 - 278_000) * 0.07, bill(state: "WA", gains: 300_000).state, 0.01
  end

  test "Pennsylvania taxes what goes into a workplace plan" do
    assert_equal bill(state: "PA", pay: 100_000).state, bill(state: "PA", pay: 100_000, untaxed_pay: 10_000).state
  end

  test "a city that taxes pay leaves retirement alone" do
    ohio = { state: "OH", place: "OH/Columbus" }

    assert_equal 2_500, bill(pay: 100_000, untaxed_pay: 10_000, **ohio).local
    assert_equal 0, bill(withdrawals: 100_000, gains: 10_000, social_security: 20_000, **ohio).local
  end

  test "a city that taxes income taxes retirement as its state does" do
    # 100,000 less New York's 8,000 deduction.
    expected = 12_000 * 0.03078 + 13_000 * 0.03762 + 25_000 * 0.03819 + 42_000 * 0.03876
    assert_in_delta expected, bill(pay: 100_000, state: "NY", place: "NY/New York City").local, 0.01
    assert_operator bill(withdrawals: 100_000, state: "NY", place: "NY/New York City").local, :>, 3_000

    yonkers = bill(pay: 100_000, state: "NY", place: "NY/Yonkers")
    assert_in_delta yonkers.state * 0.1675.to_d, yonkers.local, 0.01
  end

  test "Michigan cities tax pay and gains but not retirement accounts" do
    assert_in_delta (90_000 + 10_000 - 600) * 0.024, bill(pay: 100_000, untaxed_pay: 10_000, gains: 10_000, state: "MI", place: "MI/Detroit").local, 0.01
    assert_equal 0, bill(withdrawals: 50_000, state: "MI", place: "MI/Detroit").local
  end

  test "a flat city fee is owed by each person who works" do
    assert_equal 69, bill(pay: 100_000, state: "CO", place: "CO/Denver").local
    assert_equal 0, bill(pension: 100_000, state: "CO", place: "CO/Denver").local
  end

  test "a place that isn't listed takes the rate entered" do
    assert_equal 1_500, bill(pay: 100_000, state: "OH", place: "OH/elsewhere", local_rate: 0.015.to_d).local

    iowa = bill(pay: 100_000, state: "IA", place: "IA/elsewhere", local_rate: 0.05.to_d)
    assert_in_delta iowa.state * 0.05.to_d, iowa.local, 0.01
  end

  test "without a place, only a state where everywhere has a tax counts one" do
    assert_in_delta 99_000 * 0.0175, bill(pay: 100_000, state: "IN").local, 0.01
    assert_operator bill(pay: 100_000, state: "MD").local, :>, 2_900
    assert_equal 1_000, bill(pay: 100_000, state: "PA").local
    assert_equal 0, bill(pay: 100_000, state: "OH").local
    assert_equal bill(pay: 100_000, state: "OH"), bill(pay: 100_000, state: "OH", place: "IN/Marion County")
  end

  test "no income owes nothing" do
    Tables.states.each { |_, state| assert_equal 0, bill(state: state).total, state }
  end

  test "every place and state can be worked out, and earning more never leaves less" do
    keys = Tables.local_states.flat_map { |state| Tables.places(state).map { |_, key| [ state, key ] } } + Tables.states.map { |_, state| [ state, nil ] }

    keys.each do |state, place|
      [ false, true ].each do |joint|
        household = taxes(state: state, place: place, joint: joint, birth_years: [ 1980, 1980 ])
        kept = [ 0, 50_000, 150_000, 1_000_000 ].map { |pay| pay - household.bill(2027, income([ person(pay: pay) ])).total }
        assert_equal kept.sort, kept, "#{state} #{place}"
      end
    end
  end

  test "every table's brackets rise" do
    assert_equal 51, Tables.states.size
    assert_equal 92, Tables.places("IN").size
    assert_equal 24, Tables.places("MD").size
    assert_equal 24, Tables.places("MI").size

    tables = [ Tables::FEDERAL.slice(:single, :joint), *Tables::INCOME[:states].values.map { |state| state.slice(:single, :joint) },
               *Tables::INCOME[:states].values.flat_map { |state| (state[:changes] || []).map { |change| change.slice(:single, :joint) } } ].flat_map(&:values).map { |table| table[:brackets] }
    tables += Tables::LOCAL.values.flat_map { |state| state[:places].values.grep(Hash) }.flat_map { |place| place.slice(:single, :joint).values }
    tables.each do |table|
      assert_equal table.map(&:last).sort.uniq, table.map(&:last)
      assert_equal table.map(&:first).sort, table.map(&:first)
    end
    Tables::INCOME[:states].each { |code, state| assert_equal state.key?(:single), state.key?(:joint), code }
    Tables::INCOME[:states].each_value do |state|
      assert_empty (state[:indexed] || []) - %w[brackets deduction]
      years = (state[:changes] || []).pluck(:from)
      assert_equal years.sort.uniq, years
      assert years.all? { |year| year > Tables::STATES_YEAR }
    end
    Tables::RETIREMENT.each_key { |code| assert Tables.state?(code.to_s) }
    Tables::LOCAL.each { |code, rules| assert_includes %w[pay state state_tax income], rules[:base], code }
  end

  test "interest is income that also counts for the tax on investments, but not as retirement income" do
    income = ->(**amounts) { RetirementPlan::Taxes::Income.new(**amounts) }
    single = taxes(birth_years: [ 1980 ])

    assert_equal single.bill(2027, income.call(withdrawals: 100_000)).federal, single.bill(2027, income.call(interest: 100_000)).federal
    over = single.bill(2027, income.call(interest: 300_000)).federal - single.bill(2027, income.call(withdrawals: 300_000)).federal
    assert_in_delta 100_000 * 0.038, over, 0.02

    alabama = taxes(birth_years: [ 1950 ], state: "AL")
    assert_operator alabama.bill(2027, income.call(interest: 50_000)).state, :>, alabama.bill(2027, income.call(withdrawals: 50_000)).state
  end

  test "a move changes the state and city that tax a household from the first January on or after it" do
    ohio, texas = [ { state: "OH", place: "OH/Columbus" }, { state: "TX" } ]
    paid = income([ person(pay: 100_000) ])
    moving = taxes(**ohio, moves: { "move" => RetirementPlan::Taxes::Residence.new(**texas) })
    bills = ->(moment) { moving.with_moments({ "move" => moment }.compact).then { |settled| [ 2029, 2030, 2031 ].map { |year| settled.bill(year, paid) } } }
    before, after = [ ohio, texas ].map { |home| [ 2029, 2030, 2031 ].map { |year| taxes(**home).bill(year, paid) } }

    assert_equal [ before[0], after[1], after[2] ], bills.(RetirementPlan::Timeline::Moment.new(year: 2030, month: 1))
    assert_equal [ before[0], before[1], after[2] ], bills.(RetirementPlan::Timeline::Moment.new(year: 2030, month: 6))
    assert_equal before, bills.(nil), "never happens"
    assert_equal %i[OH TX], [ 2029, 2030 ].map { |year| moving.with_moments({ "move" => RetirementPlan::Timeline::Moment.new(year: 2030) }).state_in(year) }
  end

  test "the later of two moves counts" do
    moves = { "first" => "TX", "second" => "CA" }.transform_values { |state| RetirementPlan::Taxes::Residence.new(state: state) }
    settled = taxes(state: "OH", moves: moves).with_moments({ "second" => RetirementPlan::Timeline::Moment.new(year: 2035), "first" => RetirementPlan::Timeline::Moment.new(year: 2030) })

    assert_equal %i[OH TX CA], [ 2029, 2034, 2035 ].map { |year| settled.state_in(year) }
  end

  test "brackets fill up to what is taxed, gains on top, and add up to the tax" do
    earned = income([ person ], withdrawals: 60_000, gains: 40_000)
    filled = taxes.filled(2027, earned).sole

    assert_in_delta 100_000, filled.deduction + filled.income + filled.gains
    assert_in_delta filled.income, filled.income_bands.sum(&:amount)
    assert_in_delta filled.gains, filled.gains_bands.sum(&:amount)
    assert filled.gains_bands.first.amount.positive? && filled.gains_bands.second.amount.positive?
    assert_nil filled.income_bands.last.upto
    assert_in_delta taxes.bill(2027, earned).federal, (filled.income_bands + filled.gains_bands).sum { |band| band.amount * band.rate / 100 }, 0.01
  end

  test "the next dollar counts what it pushes up of gains and brings in of Social Security" do
    assert_in_delta 0.22, taxes.next_rate(2027, income([ person ], withdrawals: 100_000)), 0.001
    assert_in_delta 0.27, taxes.next_rate(2027, income([ person ], withdrawals: 50_000, gains: 40_000)), 0.001
    assert_in_delta 0.12 * 1.85, taxes(birth_years: [ 1950 ]).next_rate(2030, income([ person(social_security: 30_000) ], withdrawals: 40_000)), 0.001
  end

  private
    def taxes(birth_years: [ 1980 ], **options)
      RetirementPlan::Taxes.new(birth_years: birth_years, **options)
    end

    def person(**amounts)
      RetirementPlan::Taxes::Person.new(**amounts)
    end

    def income(people, **amounts)
      RetirementPlan::Taxes::Income.new(people: people, **amounts)
    end

    def bill(year: 2027, birth_year: 1980, state: nil, place: nil, local_rate: nil, withdrawals: 0, gains: 0, **amounts)
      taxes(birth_years: [ birth_year ], state: state, place: place, local_rate: local_rate).bill(year, income([ person(**amounts) ], withdrawals: withdrawals, gains: gains))
    end
end
