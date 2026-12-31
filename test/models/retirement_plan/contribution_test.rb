require "test_helper"

# No return and no inflation, on 1 January, so every figure can be read off.
class RetirementPlan::ContributionTest < ActiveSupport::TestCase
  AS_OF = Date.new(2027, 1, 1)

  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1987, end_age: 80, retirement_date: Date.new(2047, 1, 1),
                                   expected_annual_return: 0, inflation_rate: 0, streams_seeded_on: AS_OF, own_income: true)
    @cash = add_account("Cash", nil, 500_000)
    @workplace = add_account("Workplace", "401k", 10_000)
    @roth = add_account("Roth", "roth_ira", 5_000)
    @plan.eligible_funding_accounts.where.not(id: [ @cash, @workplace, @roth ]).each { |account| Balance.where(account: account).delete_all }
    @living = @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 60_000)
    @pay = @plan.streams.create!(kind: "income", name: "Salary", income_type: "salary", annual_amount: 100_000, tax_rate: 0, end_anchor: "retirement")
  end

  test "it goes to the account that was picked, up to that account's limit" do
    contribute(account: @roth, own_rate_percent: 5)
    contribute(account: @workplace, own_rate_percent: 30, employer_rate_percent: 4)

    year = accounts_in(2027)
    assert_in_delta 5_000 + 5_000, year[@roth.id], 0.05
    assert_in_delta 10_000 + 25_500 + 4_000, year[@workplace.id], 0.05
  end

  test "what the limit keeps out stays in the pay" do
    contribute(account: @workplace, own_rate_percent: 30)
    limited = end_value(2027)
    @pay.contributions.first.update!(limit_kind: "none")

    # Nothing is taxed or matched here, so only the place of the money differs.
    assert_in_delta limited, end_value(2027), 0.05
  end

  test "always funding draws on the other accounts when the income falls short" do
    @living.update!(annual_amount: 95_000)
    one = contribute(account: @workplace, own_rate_percent: 10, employer_rate_percent: 5)

    always = accounts_in(2027)
    assert_in_delta 10_000 + 15_000, always[@workplace.id], 0.05

    one.update!(funding: "income")
    from_income = accounts_in(2027)
    assert_in_delta 10_000 + 10_000, from_income[@workplace.id], 0.05
    assert_in_delta always.values.sum, from_income.values.sum, 0.05
    assert_in_delta 5_000, from_income.except(@workplace.id).values.sum - always.except(@workplace.id).values.sum, 0.05
  end

  test "new ones are always funded, within the U.S. limit where there is one" do
    assert_equal %w[always us], contribute(account: @workplace).values_at(:funding, :limit_kind)

    @user.family.update!(currency: "EUR")
    assert_equal "none", RetirementPlan::Stream.find(@pay.id).contributions.create!(account_id: @workplace.id).limit_kind
  end

  test "only a retirement account of the plan can be picked, and all of the pay is the most" do
    assert_not @pay.contributions.build(account: @cash).valid?
    assert_not @pay.contributions.build(account: @workplace, limit_kind: "custom").valid?
    assert_not @pay.contributions.build(account: @workplace, own_rate_percent: "abc").valid?

    @pay.reload.contributions.build([ { account: @workplace, own_rate_percent: 60 }, { account: @roth, own_rate_percent: 50 } ])
    assert_not @pay.valid?
    assert @pay.errors.of_kind?(:contributions, :over_pay)
  end

  test "employer accounts come first in the list" do
    employer, others = RetirementPlan::Contribution.accounts_for(@plan)
    assert_includes employer, @workplace
    assert_includes others, @roth
    assert_not_includes employer + others, @cash
  end

  test "a Roth employer contribution is taxed now and goes to a Roth" do
    @plan.update!(tax_by_bracket: true)
    one = contribute(account: @workplace, own_rate_percent: 5, employer_rate_percent: 10)
    before, tax = accounts_in(2027), simulation.taxes_in(2027)
    one.update!(roth_employer: true)
    after, taxed = accounts_in(2027), simulation.taxes_in(2027)

    assert_in_delta 10_000, before[@workplace.id] - after[@workplace.id], 0.05
    assert_in_delta 10_000, after[@roth.id] - before[@roth.id], 0.05
    assert_operator taxed.federal, :>, tax.federal
    assert_equal tax.payroll, taxed.payroll
  end

  test "a Roth catch-up contribution moves only what is over the usual limit" do
    @plan.update!(tax_by_bracket: true, birth_year: 1975)
    one = contribute(account: @workplace, own_rate_percent: 30)
    before, tax = accounts_in(2027), simulation.taxes_in(2027)
    one.update!(roth_catch_up: true)
    after, taxed = accounts_in(2027), simulation.taxes_in(2027)

    assert_in_delta 4_500, before[@workplace.id] - after[@workplace.id], 0.05
    assert_in_delta 4_500, after[@roth.id] - before[@roth.id], 0.05
    assert_operator taxed.federal, :>, tax.federal
  end

  test "Monte Carlo without any swings ends where the simulation does" do
    @plan.update!(tax_by_bracket: true, return_volatility: 0, expected_annual_return: "0.05", inflation_rate: "0.02")
    contribute(account: @workplace, own_rate_percent: 10, employer_rate_percent: 5, roth_employer: true)
    contribute(account: @roth, own_rate_percent: 3, funding: "income")
    plan = fresh

    # The run's percentiles are in today's money.
    ends = plan.simulation(as_of: AS_OF).rows.map(&:end_value_real)
    middle = plan.monte_carlo(as_of: AS_OF).percentiles.fetch(50)
    assert_operator ends.last, :>, 0
    ends.zip(middle).each { |expected, value| assert_in_delta expected, value, 1 }
  end

  test "a cached run is for the contributions it was made with" do
    one = contribute(account: @workplace, own_rate_percent: 10)
    key = RetirementPlan::MonteCarloCache.key(fresh, as_of: AS_OF)
    one.update!(funding: "income")

    assert_not_equal key, RetirementPlan::MonteCarloCache.key(fresh, as_of: AS_OF)
  end

  private
    def contribute(**attributes)
      @pay.contributions.create!(attributes)
    end

    def fresh
      RetirementPlan.find(@plan.id)
    end

    def simulation
      fresh.simulation(as_of: AS_OF)
    end

    def end_value(year)
      simulation.rows.find { |row| row.year == year }.end_value
    end

    def accounts_in(year)
      plan = fresh
      held = plan.account_pool(as_of: AS_OF)
      RetirementPlan::AccountProjection.new(simulation: plan.simulation(as_of: AS_OF), pool: held.pool, balances: held.balances)
        .rows.find { |row| row.year == year }.then { |row| row.accounts.balances }
    end

    def add_account(name, subtype, balance)
      accountable = subtype ? Investment.new(subtype: subtype) : Depository.new
      @user.family.accounts.create!(name: name, currency: "USD", balance: balance, owner: @user, accountable: accountable).tap do |account|
        account.balances.delete_all
        account.balances.create!(date: AS_OF - 1, currency: "USD", balance: balance, start_cash_balance: balance, start_non_cash_balance: 0, cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end
end
