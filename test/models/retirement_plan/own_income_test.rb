require "test_helper"

# A plan that holds its own income: what it saves is what that income leaves
# after tax and the plan's own spending. No return and no inflation, on 1
# January, so every figure can be read off.
class RetirementPlan::OwnIncomeTest < ActiveSupport::TestCase
  include EntriesTestHelper

  AS_OF = Date.new(2026, 1, 1)

  setup do
    @family = families(:dylan_family)
    @user = users(:family_member)
    RetirementPlan.where(user: @user).delete_all
    AccountShare.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1980, end_age: 70, retirement_date: Date.new(2046, 1, 1),
                                   expected_annual_return: 0, inflation_rate: 0, streams_seeded_on: AS_OF, own_income: true)
    @living = line("expense", 40_000, name: "Living costs")
  end

  test "the plan saves its income after tax, less its spending, until retirement" do
    salary(100_000, tax_rate: "0.3")

    assert_equal [ 30_000, 0 ], [ row(2026).contribution, row(2026).withdrawal ]
    assert_equal 30_000, row(2045).contribution
    assert_equal [ 0, 40_000 ], [ row(2046).contribution, row(2046).withdrawal ]
  end

  test "tracked income and spending do not move it" do
    salary(100_000)
    account = checking
    before = simulation.rows.map(&:end_value)
    create_transaction(account: account, date: Date.new(2025, 11, 1), amount: -9_000)
    create_transaction(account: account, date: Date.new(2025, 11, 2), amount: 700)

    assert_equal before, simulation.rows.map(&:end_value)
    assert_equal 100_000, fresh.projection(as_of: AS_OF).annual_income
  end

  test "spending over the income comes out of the savings" do
    salary(30_000)

    assert_equal [ 0, 10_000 ], [ row(2026).contribution, row(2026).withdrawal ]
  end

  # Six months and a day of July's 31 come before 2 July.
  test "a salary is paid up to a retirement partway through a year" do
    @plan.update!(retirement_date: Date.new(2046, 7, 2))
    @living.update!(annual_amount: 365)
    salary(36_500)

    assert_in_delta 36_500 * (6 + 1 / 31.0) / 12 - 365, row(2046).contribution, 0.01
    assert_equal 365, row(2047).withdrawal
  end

  test "moving retirement moves the salary with it" do
    salary(100_000)
    @plan.update!(retirement_date: Date.new(2036, 1, 1))

    assert_equal [ 60_000, 0 ], [ row(2035).contribution, row(2036).contribution ]
  end

  test "part-time years pay their share" do
    salary(100_000, part_time_share: "0.5", part_time_from: 2030, part_time_to: 2031)

    assert_equal [ 60_000, 10_000, 10_000, 60_000 ], (2029..2032).map { |year| row(year).contribution }
  end

  test "a raise is on top of inflation" do
    salary(100_000, growth_rate: "0.1")

    assert_equal [ 60_000, 70_000 ], [ 2026, 2027 ].map { |year| row(year).contribution }
  end

  test "a loan that ends leaves more to save, counted once" do
    salary(100_000)
    line("expense", 12_000, name: "Car loan", source: "seeded_loan", indexed: false, end_year: 2028)

    assert_equal [ 48_000, 60_000 ], [ 2028, 2029 ].map { |year| row(year).contribution }
  end

  test "this year's figures come from the plan's own lines" do
    salary(100_000, tax_rate: "0.2")
    line("expense", 10_000, name: "Car loan", source: "seeded_loan", indexed: false, end_year: 2028)
    line("income", 20_000, name: "Pension", income_type: "pension", start_at_retirement: true)

    projection = fresh.projection(as_of: AS_OF)
    assert projection.own_income?
    assert_equal [ 80_000, 50_000, 40_000 ], [ projection.annual_income, projection.annual_expenses, projection.annual_living_costs ]
    assert_equal BigDecimal("0.375"), projection.effective_savings_rate
  end

  test "retired already, a salary no longer counts" do
    salary(100_000)
    @plan.update!(retirement_date: Date.new(2020, 1, 1))

    assert_equal 0, fresh.projection(as_of: AS_OF).annual_income
  end

  # 60,000 a year saved and 40,000 spent, with nothing to start from: the 15
  # years from 2026 to 2040 need six of work to pay for the nine after them.
  test "a plan looking for its earliest retirement works until the year it finds" do
    @plan.update!(mode: "fire", retirement_date: nil, end_age: 60)
    salary(100_000)

    assert_equal 2032, fresh.solve(as_of: AS_OF).retirement_year
    assert_equal 100_000, fresh.projection(as_of: AS_OF).annual_income
  end

  test "the savings grid's middle column is the plan, and saving more never does worse" do
    @plan.update!(end_age: 80, expected_annual_return: "0.05")
    salary(75_000)
    run = fresh.monte_carlo(as_of: AS_OF)
    rates = run.heatmap[2].map { |cell| cell[:success_rate] }

    assert_equal run.success_rate, rates[2]
    assert_equal rates.sort, rates
    assert_operator rates.first, :<, rates.last
  end

  test "starting its own income seeds spending the plan never had, and no income" do
    plan = RetirementPlan.create!(user: @user, main: false, name: "New", birth_year: 1980)
    account = checking
    create_transaction(account: account, date: Date.new(2025, 11, 1), amount: -9_000)
    create_transaction(account: account, date: Date.new(2025, 11, 2), amount: 1_000)

    plan.start_own_income!(as_of: AS_OF)

    assert plan.reload.own_income?
    assert_equal [ [ "expense", 12_000 ] ], plan.streams.map { |stream| [ stream.kind, stream.annual_amount ] }
  end

  test "a copy keeps its income apart from the original's" do
    pay = salary(100_000, tax_rate: "0.3", earner: "partner")
    copy = @plan.copy!(name: "Copy")
    pay.update!(annual_amount: 50_000)

    copied = copy.streams.find_by!(name: "Salary")
    assert copy.own_income?
    assert_equal [ 100_000, BigDecimal("0.3"), "partner", true ], [ copied.annual_amount, copied.tax_rate, copied.earner, copied.end_at_retirement ]
  end

  test "amounts paid through the year add up to a year's" do
    { "week" => 52, "two_weeks" => 26, "twice_month" => 24, "month" => 12, "quarter" => 4, "year" => 1 }.each do |period, times|
      stream = @plan.streams.create!(kind: "income", name: period, amount: "1000", amount_period: period)
      assert_equal [ 1_000 * times, 1_000 ], [ stream.annual_amount, stream.reload.amount ], period
    end
  end

  test "pay from work needs a tax rate, if only 0, and other income does not" do
    pay = @plan.streams.new(kind: "income", income_type: "salary", name: "Pay", amount: "1000", tax_rate_percent: "")
    assert_not pay.valid?
    assert pay.errors.of_kind?(:tax_rate_percent, :blank)

    pay.tax_rate_percent = "x"
    assert_not pay.valid?
    assert pay.errors.of_kind?(:tax_rate_percent, :not_a_number)

    pay.tax_rate_percent = "0"
    assert pay.valid?, pay.errors.full_messages.to_s
    pay.tax_rate_percent = "100"
    assert_not pay.valid?

    assert @plan.streams.new(kind: "income", income_type: "pension", name: "Pension", amount: "1000", tax_rate_percent: "").valid?
  end

  # 100,000 less 6,000 before tax leaves 94,000, taxed at 30%: 65,800. With the
  # 6,000 and the employer's 3,000 that is 74,800, less 40,000 spent.
  test "a workplace plan takes its part before tax, and the employer adds to it" do
    salary(100_000, tax_rate: "0.3", contribution_rate: "0.06", match_rate: "0.5", match_up_to: "0.06")

    assert_equal 34_800, row(2026).contribution
    assert_equal 74_800, fresh.projection(as_of: AS_OF).annual_income
  end

  test "the match stops at its share of pay, and follows a smaller contribution" do
    pay = salary(100_000, match_rate: "0.5", match_up_to: "0.06")
    { "0.1" => "0.03", "0.04" => "0.02", "0" => "0" }.each do |own, employer|
      pay.contribution_rate = own
      assert_equal BigDecimal(employer), pay.employer_rate
    end
  end

  test "a match needs the share of pay it is on" do
    pay = @plan.streams.new(kind: "income", income_type: "salary", name: "Pay", amount: "1000", contribution_rate_percent: "6", match_rate_percent: "50", match_up_to_percent: "")
    assert_not pay.valid?
    assert pay.errors.of_kind?(:match_up_to_percent, :blank)

    pay.match_up_to_percent = "6"
    assert pay.valid?, pay.errors.full_messages.to_s
    pay.income_type = "pension"
    pay.valid?
    assert_equal [ 0, 0, 0 ], [ pay.contribution_rate, pay.match_rate, pay.match_up_to ]
  end

  test "a part-time stretch needs its share and its years" do
    pay = @plan.streams.new(kind: "income", name: "Pay", amount: "1000", part_time_share_percent: "50")
    assert_not pay.valid?
    pay.assign_attributes(part_time_from: 2031, part_time_to: 2030)
    assert_not pay.valid?
    pay.part_time_to = 2031
    assert pay.valid?, pay.errors.full_messages.to_s
  end

  test "spending keeps none of the settings income has" do
    stream = @plan.streams.create!(kind: "expense", name: "Rent", amount: "1000", income_type: "salary", earner: "partner",
                                   tax_rate_percent: "20", part_time_share_percent: "50")
    assert_equal [ nil, nil, 0, nil ], [ stream.income_type, stream.earner, stream.tax_rate, stream.part_time_share ]
  end

  private
    def fresh
      RetirementPlan.find(@plan.id)
    end

    def simulation
      fresh.simulation(as_of: AS_OF)
    end

    def row(year)
      simulation.rows.find { |candidate| candidate.year == year }
    end

    def checking
      @family.accounts.create!(name: "Checking", balance: 0, currency: @family.currency, accountable: Depository.new, owner: @user)
    end

    def line(kind, amount, name:, **attributes)
      @plan.streams.create!(kind: kind, name: name, annual_amount: amount, valued_on: AS_OF, **attributes)
    end

    def salary(amount, **attributes)
      line("income", amount, name: "Salary", income_type: "salary", end_at_retirement: true, **attributes)
    end
end
