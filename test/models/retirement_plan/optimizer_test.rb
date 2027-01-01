require "test_helper"

class RetirementPlan::OptimizerTest < ActiveSupport::TestCase
  setup do
    travel_to Date.new(2026, 6, 1)
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @as_of = Date.new(Date.current.year, 1, 1)
    @year = @as_of.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 62, end_age: 90, retirement_date: @as_of, streams_seeded_on: @as_of, tax_by_bracket: true, expected_annual_return: 0.06)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 60_000)
    accounts(:investment).accountable.update!(subtype: "ira")
    hold accounts(:depository) => 400_000, accounts(:investment) => 1_500_000
  end

  test "ranks by the goal, against the plan as it is" do
    estate, taxes, worth = %w[estate taxes net_worth].map { |goal| optimizer(goal: goal) }

    assert_operator estate.ranked.first.net_estate, :>, estate.current.net_estate
    assert_operator taxes.ranked.first.taxes_and_penalties, :<=, estate.ranked.first.taxes_and_penalties
    assert_operator worth.ranked.first.net_worth, :>=, estate.ranked.first.net_worth
    assert estate.ranked.each_cons(2).all? { |better, worse| better.net_estate >= worse.net_estate }
  end

  test "the lowest tax counts what taking money out early costs" do
    @plan.update!(birth_year: @year - 45)
    roth = @user.family.accounts.create!(name: "Roth", balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: "roth_ira"))
    hold accounts(:depository) => 300_000, accounts(:investment) => 900_000, roth => 400_000
    ranked = optimizer(goal: "taxes").ranked.select(&:lasts)

    assert ranked.each_cons(2).all? { |better, worse| better.taxes + better.penalties <= worse.taxes + worse.penalties }
    assert_not_equal ranked.min_by(&:taxes), ranked.first, "one with less tax costs more in all"
  end

  test "the plan as it is and a try come to what the plan does with those settings" do
    best = optimizer.ranked.find(&:strategy?)
    assert_in_delta outlook(@plan).estate(balance_sheet: balance_sheet).net, optimizer.current.net_estate, 1

    @plan.update!(best.settings)
    saved = outlook(RetirementPlan.find(@plan.id))
    assert_in_delta best.net_estate, saved.estate(balance_sheet: balance_sheet).net, 1
    assert_in_delta best.taxes, saved.simulation.lifetime_taxes, 1
  end

  test "a plan that retires as early as it can is tried from the month it does" do
    hold accounts(:depository) => 100_000, accounts(:investment) => 500_000
    @plan.update!(mode: "fire", birth_year: @year - 45, retirement_date: nil)
    @plan.streams.create!(kind: "income", name: "Salary", annual_amount: 180_000, income_type: "salary", end_at_retirement: true)
    retires = outlook(@plan).simulation.retirement_on

    assert_operator retires.month, :>, 1, "needs a month that isn't the first of its year"
    assert_in_delta outlook(@plan).estate(balance_sheet: balance_sheet).net, optimizer.current.net_estate, 1
  end

  test "a try's years add up to its figures" do
    found = optimizer
    best = found.ranked.find(&:strategy?)
    path = found.path_of(best)

    assert_in_delta best.taxes, path.taxes.values.sum, 1
    assert_in_delta best.net_estate, path.estate.values.last, 1
    assert_in_delta best.net_worth, path.net_worth.values.last, 1
    assert_equal (@year..@year + 28).to_a, path.estate.keys
  end

  test "tells tax paid early from tax saved later" do
    found = optimizer
    path, saved = found.path_of(found.attempt(@plan.strategy_settings.merge("strategy_bracket" => 22, "strategy_converts" => true))), found.path_of(found.current)
    payback = path.payback_against(saved)

    extra = path.taxes.sum { |year, amount| year <= payback.year ? amount - saved.taxes[year] : 0 }
    assert_in_delta extra, payback.extra, 1
    assert_in_delta path.taxes.values.sum - saved.taxes.values.sum, payback.extra - payback.saved, 1
    assert_nil saved.payback_against(saved)
    assert_in_delta saved.heirs_tax - path.heirs_tax, path.heirs_saving_against(saved), 1
    assert_nil saved.heirs_saving_against(path)
  end

  test "a What If is compared with its plan's strategy, and its own other changes" do
    @plan.update!(strategy_bracket: 12, strategy_converts: true)
    draft = @plan.start_what_if!
    draft.update!(strategy_bracket: 24, end_age: 85)
    saved = draft.with_saved_strategy(as_of: Date.current)

    assert_equal [ 12, 85 ], [ saved.strategy_bracket, saved.end_age ]
    assert_equal 24, draft.reload.strategy_bracket
    assert_same @plan, @plan.with_saved_strategy(as_of: Date.current)
  end

  test "searching saves nothing" do
    assert_no_changes -> { @plan.reload.attributes } do
      optimizer.ranked
    end
  end

  test "a plan that lasts comes before any that doesn't, and running out later before sooner" do
    @plan.streams.first.update!(annual_amount: 130_000)
    ranked = optimizer.ranked

    lasting = ranked.map(&:lasts)
    assert_equal lasting.sort_by { |lasts| lasts ? 0 : 1 }, lasting
    short = ranked.reject(&:lasts).map(&:depletion_year)
    assert_equal short.sort.reverse, short
  end

  test "says what the best strategy adds once unspent withdrawals are invested" do
    hold accounts(:depository) => 400_000, accounts(:investment) => 3_000_000
    @plan.account_settings.create!(account: accounts(:depository), growth_rate: 0.001)
    assert_nil optimizer.idle, "has nowhere better to go"

    brokerage = open_brokerage
    assert_nil optimizer.idle, "goes to the brokerage account already"

    @plan.update!(savings_account: accounts(:depository))
    found = optimizer
    idle = found.idle
    gain = found.ranked.first.net_estate - found.current.net_estate

    assert_equal [ accounts(:depository).id, brokerage.id ], [ idle.held_in, idle.invested_in ]
    assert_in_delta 0.001, idle.growth_rate
    assert_operator idle.gain, :<, gain * 0.9
    assert_nil optimizer(goal: "taxes").idle
  end

  test "money that isn't left idle explains nothing" do
    open_brokerage
    @plan.update!(savings_account: accounts(:depository))
    @plan.streams.first.update!(annual_amount: 110_000)

    assert_nil optimizer.idle, "spends all that has to come out"
  end

  test "keeps income to the limits of health insurance where that pays" do
    @plan.streams.create!(kind: "expense", preset: "marketplace", name: "Insurance", annual_amount: 26_000, end_year: @year + 2)
    @plan.streams.create!(kind: "expense", preset: "medicare", name: "Medicare", annual_amount: 3_000, start_year: @year + 3)
    limits = %w[strategy_subsidy_limit strategy_surcharge_tier]
    best = optimizer.ranked.first
    assert best.settings.values_at(*limits).any?, best.settings.inspect
    assert_operator best.net_estate, :>, optimizer.ranked.find { |one| one.settings.values_at(*limits).none? }.net_estate + 1_000

    @plan.update!(strategy_bracket: 24, strategy_converts: true)
    cheapest = optimizer(goal: "health")
    assert cheapest.possible?
    assert_operator cheapest.ranked.first.health, :<, cheapest.current.health
    assert_nil cheapest.idle
  end

  test "a subsidy limit kept keeps the subsidy that conversions would lose" do
    @plan.streams.create!(kind: "expense", preset: "marketplace", name: "Insurance", annual_amount: 26_000, end_year: @year + 2)
    subsidies = [ nil, 400 ].map do |limit|
      @plan.update!(strategy_bracket: 24, strategy_converts: true, strategy_subsidy_limit: limit)
      simulation = outlook(RetirementPlan.find(@plan.id)).simulation
      (@year..@year + 2).map { |year| simulation.taxes_in(year).subsidy }
    end

    assert_equal [ 0, 0, 0 ], subsidies.first
    assert subsidies.last.all?(&:positive?), subsidies.last.inspect
  end

  test "keeps gains untaxed where that pays, for a plan with investments to sell" do
    assert optimizer.ranked.none? { |one| one.settings["strategy_gains_limit"] }, "has none"

    accounts(:investment).accountable.update!(subtype: "brokerage")
    @plan.account_settings.create!(account: accounts(:investment), paid_in: 300_000)
    ira = @user.family.accounts.create!(name: "IRA", balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: "ira"))
    hold accounts(:depository) => 10_000, accounts(:investment) => 1_500_000, ira => 1_200_000

    found = optimizer.tap(&:ranked)
    assert found.ranked.any? { |one| one.settings["strategy_gains_limit"] }
    alone = found.tried.values.select { |one| one.settings["harvests_gains_limit"] }
    assert alone.any?
    assert alone.all? { |one| one.settings["strategy_harvests"] }
  end

  test "a strategy switched off does nothing and keeps its settings" do
    plain = optimizer.current
    @plan.update!(strategy_bracket: 12, strategy_converts: true, conversions_until_age: 70)
    assert_not_equal plain.taxes, optimizer.current.taxes

    @plan.update!(strategy_on: false)
    assert_equal [ 12, true, 70 ], optimizer.current.settings.values_at("strategy_bracket", "strategy_converts", "conversions_until_age")
    assert_equal [ plain.taxes, plain.net_estate ], [ optimizer.current.taxes, optimizer.current.net_estate ]
    assert_not optimizer.current.strategy?
    assert_nil RetirementPlan.find(@plan.id).tax_strategy(as_of: @as_of)
  end

  test "health insurance is no goal without any that goes by income" do
    assert_not optimizer(goal: "health").possible?
    assert optimizer.ranked.all? { |one| one.health.nil? && one.settings["strategy_subsidy_limit"].nil? }
  end

  test "needs tax by the brackets and something to project" do
    assert optimizer.possible?

    @plan.update!(tax_by_bracket: false)
    assert_not optimizer.possible?
    @plan.update!(tax_by_bracket: true, retirement_date: nil)
    assert_not optimizer.possible?
  end

  test "tries every module and mix of them, and only what the plan has accounts for" do
    mixes = ->(found) { found.tried.values.select(&:strategy?).map { |one| RetirementPlan::TaxStrategies::MODULES.select { |name| one.settings["strategy_#{name}"] } }.uniq }
    found = optimizer(depth: "quick").tap(&:ranked)
    assert_equal [ %w[converts], %w[converts shields], %w[shields] ], mixes.call(found).sort

    open_brokerage
    found = optimizer(depth: "quick").tap(&:ranked)
    assert_equal 7, mixes.call(found).size
  end

  test "a deeper search tries more, never finds less, and aims for more kinds of target" do
    quick, standard = %w[quick standard].map { |depth| optimizer(depth: depth).tap(&:ranked) }

    assert_operator quick.tried.size, :<, standard.tried.size
    assert_operator standard.ranked.first.net_estate, :>=, quick.ranked.first.net_estate
    kinds = optimizer(depth: "extreme").send(:targets).map { |target| target.fetch("strategy_target", "bracket") }.uniq
    assert_equal RetirementPlan::TaxStrategies::TARGETS.keys, kinds
  end

  test "a search goes on from where it ran out of time" do
    whole = optimizer(depth: "quick").tap(&:ranked)
    stopped = optimizer(depth: "quick")
    assert_not stopped.advance(seconds: -1)
    assert_empty stopped.tried

    part = whole.tried.first(5).to_h
    resumed = optimizer(depth: "quick", tried: part)
    assert resumed.advance(seconds: 60)
    assert_equal whole.ranked, resumed.ranked
  end

  test "the lowest tax rate and the fewest required withdrawals are goals too" do
    %w[rate required].each do |goal|
      found = optimizer(goal: goal, depth: "quick")
      assert found.better?(found.ranked.first), goal
    end
    assert_not_includes RetirementPlan::Optimizer.goals_for(@plan), "surcharges"
  end

  test "even a quick search does as well as the common strategies" do
    open_brokerage
    found = optimizer(depth: "quick")
    RetirementPlan::CommonStrategies::ALL.each do |key, settings|
      common = found.attempt(RetirementPlan::TaxStrategies::BLANK.merge(settings, "withdrawal_order" => []))
      assert_operator found.ranked.first.net_estate, :>=, common.net_estate, key
    end
  end

  test "every common strategy can be used" do
    RetirementPlan::CommonStrategies::ALL.each do |key, settings|
      @plan.assign_attributes(RetirementPlan::TaxStrategies::BLANK.merge(settings))
      assert @plan.valid?, key
      assert @plan.tax_strategy(as_of: @as_of), key
    end
    assert_equal 13, RetirementPlan::CommonStrategies::ALL.size
  end

  test "a path adds up what its strategy changes, by account" do
    plain, best = optimizer.then { |found| [ found.current, found.ranked.find { |one| one.settings["strategy_converts"] } ].map { |one| [ one, found.path_of(one) ] } }
    try, path = best

    assert_in_delta try.taxes, path.total_tax, 1
    assert_equal [ accounts(:investment).id ], path.converted.keys
    assert_operator path.required, :<, plain.last.required
    assert_operator path.average_rate, :>, 0
    assert_empty plain.last.converted
    assert_equal 0, path.penalties
    assert_nil path.surcharges

    records = path.simulation.records
    assert_in_delta records.sum { |record| record.sources.sum(&:amount) / path.simulation.inflation_to_end_of(record.year) }, path.withdrawn.values.sum, 1
  end

  private
    def optimizer(**options)
      RetirementPlan::Optimizer.new(RetirementPlan.find(@plan.id), balance_sheet: balance_sheet, as_of: @as_of, **options)
    end

    def open_brokerage
      brokerage = @user.family.accounts.create!(name: "Brokerage", balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: "brokerage"))
      hold brokerage => 100_000
      @plan.account_settings.create!(account: brokerage, growth_rate: 0.07)
      brokerage
    end

    def outlook(plan)
      RetirementPlan::Outlook.new(plan, as_of: @as_of)
    end

    def balance_sheet
      @user.family.balance_sheet(user: @user)
    end

    def hold(amounts)
      amounts.each do |account, amount|
        account.balances.delete_all
        account.balances.create!(date: @as_of, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                                 cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
      end
    end
end
