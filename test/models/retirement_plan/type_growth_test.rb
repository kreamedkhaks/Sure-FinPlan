require "test_helper"

class RetirementPlan::TypeGrowthTest < ActiveSupport::TestCase
  AS_OF = Date.new(2027, 1, 1)

  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).destroy_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1985, end_age: 90, retirement_date: Date.new(2045, 1, 1), own_income: true,
                                   expected_annual_return: "0.07", inflation_rate: "0.03")
    @plan.streams.create!(kind: "expense", source: "manual", name: "Late", annual_amount: 1, start_year: 2060, valued_on: AS_OF)
    @cash = accounts(:depository)
    @invested = accounts(:investment)
    hold({ @cash => 20_000, @invested => 100_000 })
  end

  test "every type of account Sure has is told apart" do
    types = {
      Depository.new(subtype: "checking") => "cash", Depository.new(subtype: "savings") => "savings", Depository.new(subtype: "cd") => "savings",
      Investment.new(subtype: "brokerage") => "brokerage", Investment.new(subtype: "401k") => "retirement", Investment.new(subtype: "roth_ira") => "retirement",
      Investment.new(subtype: "hsa") => "retirement", Investment.new(subtype: "529_plan") => "retirement",
      Crypto.new(subtype: "wallet") => "crypto", Property.new => "property", Vehicle.new => nil, OtherAsset.new => nil
    }

    types.each do |accountable, type|
      account = Account.new(accountable: accountable)
      if type.nil?
        assert_nil RetirementPlan::TypeGrowth.type_of(account), accountable.class.name
      else
        assert_equal type, RetirementPlan::TypeGrowth.type_of(account), "#{accountable.class} #{accountable.subtype}"
      end
    end
  end

  test "accounts grow at the rate of their type, and brokerage at the plan's" do
    assert_nil @plan.simulated_accounts(as_of: AS_OF)
    @plan.update!(cash_growth_rate_percent: "0.1")

    row = reloaded.simulation(as_of: AS_OF).rows.first

    assert_in_delta 20_000 * 1.001 + 100_000 * 1.07, row.end_value, 0.01
  end

  test "an account's own rate comes before its type's" do
    @plan.update!(cash_growth_rate_percent: "0.1")
    @plan.account_settings.create!(account: @cash, growth_rate: "0.05")

    assert_in_delta 20_000 * 1.05 + 100_000 * 1.07, reloaded.simulation(as_of: AS_OF).rows.first.end_value, 0.01
  end

  test "suggested settings leave a type's rate alone" do
    @plan.update!(cash_growth_rate_percent: "0.1")
    @plan.suggest_account_settings!

    assert_nil @plan.account_setting_for(@cash).growth_rate
  end

  test "real estate grows in net worth, and keeps its value without a rate" do
    sheet = @user.family.balance_sheet(user: @user)
    today, later = net_worth(sheet)
    assert_operator today, :>, 0
    assert_equal today, later

    @plan.update!(property_growth_rate_percent: "5")

    assert_in_delta today * (1.05.to_d / 1.03.to_d), net_worth(sheet).last, 0.01
  end

  test "a blank rate goes back to the plan's, and one that is no number is refused" do
    @plan.update!(crypto_growth_rate_percent: "0")
    assert_equal 0, reloaded.crypto_growth_rate

    @plan.update!(crypto_growth_rate_percent: "")
    assert_empty reloaded.growth_rates

    assert_not @plan.update(crypto_growth_rate_percent: "abc")
    assert_not @plan.update(crypto_growth_rate_percent: "900")
  end

  test "a copy keeps the rates, and changing one runs the simulated markets again" do
    @plan.update!(cash_growth_rate_percent: "0.1")
    before = RetirementPlan::MonteCarloCache.key(reloaded, as_of: AS_OF)
    assert_equal @plan.growth_rates, @plan.copy!(name: "Copy").growth_rates

    @plan.update!(cash_growth_rate_percent: "1")
    assert_not_equal before, RetirementPlan::MonteCarloCache.key(reloaded, as_of: AS_OF)
  end

  private
    def reloaded
      RetirementPlan.find(@plan.id)
    end

    # Today's real estate and the first year's end, in today's money.
    def net_worth(sheet)
      projected = RetirementPlan::Outlook.new(reloaded, as_of: AS_OF).net_worth(balance_sheet: sheet)
      [ projected.today.property, projected.rows.first.property ]
    end

    # The plan's accounts and what each holds; no others fund it.
    def hold(balances)
      balances.each do |account, balance|
        account.balances.delete_all
        account.balances.create!(date: AS_OF - 1, currency: account.currency, balance: balance, start_cash_balance: balance, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
        @plan.funding_links.create!(account: account)
      end
    end
end
