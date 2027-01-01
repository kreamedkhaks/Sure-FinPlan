require "test_helper"

class RetirementPlan::AccountGrowthTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 12, 29)

  setup do
    IncomeStatement.any_instance.stubs(:median_income).returns(BigDecimal("0"))
    IncomeStatement.any_instance.stubs(:median_expense).returns(BigDecimal("0"))
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).destroy_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, end_age: 90, retirement_date: Date.new(2045, 1, 1), own_income: true,
                                   expected_annual_return: "0.07", inflation_rate: "0.03")
    @plan.streams.create!(kind: "expense", source: "manual", name: "Living", annual_amount: 400, valued_on: AS_OF)
    @plan.streams.create!(kind: "income", source: "manual", name: "Pay", annual_amount: 1000, valued_on: AS_OF, end_anchor: "retirement",
                          income_type: "salary", tax_rate: "0.2", contribution_rate_percent: 10, employer_rate_percent: 3)
    @cash = accounts(:depository)
    @invested = accounts(:investment)
    hold({ @cash => 20_000, @invested => 100_000 })
  end

  test "a glide path follows investments but leaves bank accounts and custom growth alone" do
    @plan.update!(allocation: { enabled: "1", start_stocks: "75" })
    pots = reloaded.simulated_accounts(as_of: AS_OF).pool.pots.index_by(&:id)
    assert_nil pots.fetch(@cash.id).glide_path
    assert_equal "75", pots.fetch(@invested.id).glide_path.settings["start_stocks"]
    set @invested, growth_rate: "0.045"
    overridden = reloaded.account_pool(as_of: AS_OF).pool.pots.find { |pot| pot.id == @invested.id }
    assert_nil overridden.glide_path
    assert_equal 0.045.to_d, overridden.growth_in(2055)
  end

  test "a plan without settings for its accounts is worked out as one pot" do
    assert_nil @plan.simulated_accounts(as_of: AS_OF)
    assert_equal 120_000, @plan.account_pool(as_of: AS_OF).balances.values.sum
  end

  test "accounts on the plan's rate add up to the one pot" do
    one_pot = @plan.simulation(as_of: AS_OF).rows
    # A rate of its own keeps cash steady, so the accounts are told apart.
    set @cash, growth_rate: "0.07"

    by_account = reloaded.simulation(as_of: AS_OF)

    assert by_account.accounts
    one_pot.zip(by_account.rows) do |expected, row|
      %i[start_value contribution withdrawal growth end_value end_value_real].each do |figure|
        assert_in_delta expected.public_send(figure), row.public_send(figure), 0.01, "#{figure} in #{row.year}"
      end
    end
    assert_in_delta @plan.simulation(as_of: AS_OF).value_at_retirement.to_f, by_account.value_at_retirement.to_f, 0.01 if by_account.value_at_retirement
  end

  test "each account grows at its own rate, less its fee" do
    set @invested, growth_rate: "0.10", fee_rate: "0.02"
    set @cash, growth_rate: "0"
    @plan.streams.destroy_all
    @plan.streams.create!(kind: "expense", source: "manual", name: "Late", annual_amount: 1, start_year: 2060, valued_on: AS_OF)

    row = reloaded.simulation(as_of: Date.new(2027, 1, 1)).rows.first

    assert_in_delta 20_000 + 100_000 * 1.10 * 0.98, row.end_value, 0.01
  end

  test "what a workplace plan takes goes to a retirement account, and the rest to cash" do
    retirement = add_account("401(k)", "401k", 1)
    set retirement, growth_rate: "0.05"

    projection = projection_of(reloaded, as_of: Date.new(2027, 1, 1))
    balances = projection.rows.first.accounts.balances

    # 10% of 1,000 and the employer's 3%, a twelfth a month, on 1 at 5%.
    assert_in_delta 1.05 + 130 * 1.022715, balances.fetch(retirement.id), 0.05
    # 90% of 1,000 after 20% tax, less 400 of spending.
    assert_in_delta 20_000 * 1.07 + 320 * 1.031691, balances.fetch(@cash.id), 0.5
  end

  test "savings go to the account the plan names" do
    @plan.update!(savings_account: @invested)

    assert_equal @invested.id, reloaded.account_pool(as_of: AS_OF).pool.savings_to
    assert_not @plan.update(savings_account: accounts(:property))
  end

  test "required withdrawals that aren't spent go to the biggest brokerage account" do
    small = add_account("A brokerage", "brokerage", 5_000)
    add_account("College", "529_plan", 900_000)
    add_account("IRA", "ira", 500_000)
    @plan.update!(tax_by_bracket: true)

    assert_equal @cash.id, reloaded.account_pool(as_of: AS_OF).pool.savings_to
    assert_equal @invested, reloaded.unspent_withdrawals_account(as_of: AS_OF)
    set @invested, access: "never"
    assert_equal small, reloaded.unspent_withdrawals_account(as_of: AS_OF)
  end

  test "an account chosen for savings takes them instead, unless it is for retirement" do
    ira = add_account("IRA", "ira", 500_000)
    @plan.update!(tax_by_bracket: true, savings_account: @cash)
    assert_equal @cash, reloaded.unspent_withdrawals_account(as_of: AS_OF)

    @plan.update!(savings_account: ira)
    assert_equal @invested, reloaded.unspent_withdrawals_account(as_of: AS_OF)
  end

  test "without a brokerage account they go to cash" do
    @invested.accountable.update!(subtype: "ira")
    @plan.update!(tax_by_bracket: true)
    assert_equal @cash, reloaded.unspent_withdrawals_account(as_of: AS_OF)

    @plan.update!(tax_by_bracket: false)
    assert_nil reloaded.unspent_withdrawals_account(as_of: AS_OF)
  end

  test "money that cannot be used yet does not pay for a year" do
    set @invested, access: "never"
    @plan.streams.create!(kind: "one_off", source: "manual", name: "Boat", annual_amount: 50_000, start_year: 2027, valued_on: AS_OF)

    simulation = reloaded.simulation(as_of: AS_OF)

    assert_equal 2027, simulation.depletion_year
    assert_operator simulation.rows.second.end_value, :>, 100_000
  end

  test "an early withdrawal costs its penalty" do
    set @invested, access: "penalty", access_age: 60, penalty_rate: "0.1"
    @plan.streams.destroy_all
    @plan.streams.create!(kind: "one_off", source: "manual", name: "Boat", annual_amount: 65_000, start_year: 2027, indexed: false, valued_on: AS_OF)

    row = reloaded.simulation(as_of: Date.new(2027, 1, 1), retirement_year: 2027).rows.first

    assert_in_delta 20_000 + 45_000 / 0.9, row.withdrawal, 0.01
    assert_in_delta row.start_value - row.withdrawal + row.growth + row.contribution, row.end_value, 0.01
  end

  test "an overdraft is owed out of the other accounts" do
    hold({ @cash => -5_000 })

    balances = reloaded.account_pool(as_of: AS_OF).balances

    assert_equal 0, balances.fetch(@cash.id)
    assert_equal 95_000, balances.fetch(@invested.id)
  end

  test "the detail by account adds up to the plan" do
    set @invested, growth_rate: "0.08", fee_rate: "0.01"
    set @cash, growth_rate: "0.03"
    set add_account("IRA", "ira", 30_000), access: "penalty", access_age: 60, penalty_rate: "0.1"

    plan = reloaded
    plan.simulation(as_of: AS_OF).rows.zip(projection_of(plan).rows) do |row, detail|
      assert_in_delta row.end_value, detail.end_value, 0.01, row.year
    end
  end

  test "with markets that do not move, the simulated ones are the projection" do
    set @invested, growth_rate: "0.08", fee_rate: "0.01", access: "penalty", access_age: 60, penalty_rate: "0.1"
    set @cash, growth_rate: "0.03"
    plan = reloaded
    simulation = plan.simulation(as_of: AS_OF)

    lasted, values = RetirementPlan::AccountReplay.new(simulation).call([ 1.0 ] * simulation.rows.size, keep_values: true)

    assert_equal simulation.survives?, lasted
    simulation.rows.zip(values) { |row, value| assert_in_delta row.end_value.to_f, value, 0.01, row.year }
  end

  test "cash on a rate of its own holds steady while the markets move" do
    set @cash, growth_rate: "0.03"
    simulation = reloaded.simulation(as_of: Date.new(2027, 1, 1))
    years = simulation.rows.size

    calm, stormy = [ 1.0, 0.5 ].map { |market| RetirementPlan::AccountReplay.new(simulation).call([ market ] * years, keep_values: true).last.first }

    assert_in_delta 100_000 * 1.07 / 2, calm - stormy, 1
  end

  test "simulated markets run on the accounts, and a changed setting is a new result" do
    before = RetirementPlan::MonteCarloCache.key(@plan, as_of: AS_OF)
    set @invested, growth_rate: "0.02"
    plan = reloaded

    assert_not_equal before, RetirementPlan::MonteCarloCache.key(plan, as_of: AS_OF)
    run = plan.monte_carlo(as_of: AS_OF)
    assert_equal RetirementPlan::MonteCarlo::ACCOUNT_PATHS, run.paths
    assert_equal run.success_rate, run.heatmap[2][2][:success_rate]
  end

  test "a retirement account goes by its usual rules until its setting says otherwise" do
    retirement = add_account("401(k)", "401k", 1)
    pot = -> { reloaded.account_pool(as_of: AS_OF).pool.pots.find { |one| one.id == retirement.id } }

    assert reloaded.simulated_accounts(as_of: AS_OF)
    assert_equal [ 2044, 7, "0.1".to_d ], [ pot.call.access_year, pot.call.access_month, pot.call.penalty_rate ], "59 and a half, born in January unless they say"

    set retirement, access: "open"
    assert_nil pot.call.access_year
    assert_nil reloaded.simulated_accounts(as_of: AS_OF)
  end

  test "a partner's account opens by the partner's age" do
    retirement = add_account("401(k)", "401k", 1)
    pot = -> { reloaded.account_pool(as_of: AS_OF).pool.pots.find { |one| one.id == retirement.id } }
    @plan.update!(partner_birth_year: 1975)
    opening = -> { [ pot.call.owner, pot.call.access_year, pot.call.access_month ] }
    assert_equal [ :you, 2044, 7 ], opening.call

    set retirement, owner: "partner"
    assert_equal [ :partner, 2034, 7 ], opening.call

    @plan.update!(birth_month: 3, partner_birth_month: 10)
    assert_equal [ :partner, 2035, 4 ], opening.call
    set retirement, owner: "you", access: "locked", access_age: 60
    assert_equal [ :you, 2045, 3 ], opening.call
  end

  test "what was paid into a Roth is what the user says, or half of it" do
    roth = add_account("Roth", "roth_ira", 10_000)
    paid_in = -> { reloaded.account_pool(as_of: AS_OF).paid_in }
    assert_equal({ roth.id => 5_000 }, paid_in.call)

    set roth, paid_in: 2_000
    assert_equal({ roth.id => 2_000 }, paid_in.call)

    set roth, paid_in: 12_000
    assert_equal({ roth.id => 10_000 }, paid_in.call)
  end

  test "simulated markets that do not move take a Roth's layers as the projection does" do
    hold({ @cash => 1_000, @invested => 5_000 })
    roth = add_account("Roth", "roth_ira", 60_000)
    set roth, paid_in: 20_000
    @plan.streams.destroy_all
    @plan.streams.create!(kind: "expense", source: "manual", name: "Living", annual_amount: 3_000, valued_on: AS_OF)
    simulation = reloaded.simulation(as_of: AS_OF, retirement_year: 2027)
    lasted, values = RetirementPlan::AccountReplay.new(simulation).call([ 1.0 ] * simulation.rows.size, keep_values: true)

    assert_operator simulation.records.sum { |record| record.accounts.penalty }, :>, 0
    assert_equal simulation.survives?, lasted
    simulation.rows.zip(values) { |row, value| assert_in_delta row.end_value.to_f, value, 0.01, row.year }
  end

  test "suggestions leave the accounts already set as they are" do
    retirement = add_account("401(k)", "401k", 1)
    set @cash, growth_rate: "0.01"

    @plan.suggest_account_settings!

    assert_equal BigDecimal("0.01"), @plan.account_setting_for(@cash).growth_rate
    # Its usual penalty needs no setting.
    assert @plan.account_setting_for(retirement).new_record?
    assert @plan.account_setting_for(@invested).new_record?
    assert_equal 0, @plan.suggest_account_settings!
  end

  test "a copy and a kept draft take the settings along" do
    set @invested, growth_rate: "0.02"
    draft = @plan.start_what_if!
    assert_equal BigDecimal("0.02"), draft.account_setting_for(@invested).growth_rate

    draft.account_setting_for(@invested).update!(growth_rate: "0.09")
    kept = draft.keep_what_if!

    assert_equal BigDecimal("0.09"), RetirementPlan.find(kept.id).account_setting_for(@invested).growth_rate
  end

  test "settings are checked" do
    setting = @plan.account_setting_for(@invested)

    assert_not setting.tap { |s| s.assign_attributes(growth_rate_percent: "lots", access: "locked", access_age: nil) }.valid?
    assert_equal %i[access_age growth_rate_percent], setting.errors.attribute_names.sort
    assert_not setting.dup.tap { |s| s.assign_attributes(growth_rate_percent: "", access: "open", owner: "a neighbour", paid_in: -1) }.valid?
    assert_not RetirementPlan::AccountSetting.new(retirement_plan: @plan, account: accounts(:vehicle)).valid?
    assert_not RetirementPlan::AccountSetting.new(retirement_plan: @plan, account: accounts(:property), access: "never").valid?

    setting.update!(growth_rate_percent: "", fee_rate_percent: "0.5", access: "open", access_age: 60, penalty_rate_percent: "10")
    assert_equal [ nil, BigDecimal("0.005"), nil, 0 ], [ setting.growth_rate, setting.fee_rate, setting.access_age, setting.penalty_rate ]
  end

  private
    def reloaded
      RetirementPlan.find(@plan.id)
    end

    def set(account, **attributes)
      @plan.account_setting_for(account).update!(attributes)
    end

    def add_account(name, subtype, balance)
      account = @user.family.accounts.create!(name: name, currency: "USD", balance: balance, owner: @user, accountable: Investment.new(subtype: subtype))
      account.balances.destroy_all
      hold({ account => balance })
      account
    end

    # Fixes what the accounts hold; others hold nothing.
    def hold(amounts)
      Balance.where(account: @plan.eligible_funding_accounts.where.not(id: amounts.keys)).delete_all if amounts.size > 1
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: AS_OF - 1, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end

    def projection_of(plan, as_of: AS_OF)
      accounts = plan.account_pool(as_of: as_of)
      RetirementPlan::AccountProjection.new(simulation: plan.simulation(as_of: as_of), pool: accounts.pool, balances: accounts.balances)
    end
end
