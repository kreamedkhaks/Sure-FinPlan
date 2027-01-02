require "test_helper"

class RetirementPlansControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @other = users(:family_member)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, @other ]).delete_all
    sign_in @user
    ensure_tailwind_build
  end

  test "a user without preview access is turned away from every planner page" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get retirement_plan_url
    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])

    patch preview_retirement_plan_url, params: { retirement_plan: { end_age: "85" } }
    assert_redirected_to root_path

    assert_no_difference "RetirementPlan.count" do
      patch retirement_plan_url, params: { retirement_plan: { end_age: "85" } }
    end
    assert_redirected_to root_path
  end

  test "a user with preview access sees the planner" do
    get retirement_plan_url

    assert_response :success
    assert_select "h1", text: I18n.t("retirement_plans.show.title")
  end

  test "the panel opens on the defaults when nothing is saved" do
    get retirement_plan_url

    assert_response :success
    assert_select "input[name='retirement_plan[safe_withdrawal_rate_percent]'][value='4']"
    assert_select "input[name='retirement_plan[expected_annual_return_percent]'][value='5']", count: 1
  end

  # The rate is a share of tracked income, so the panel names that income.
  # Spending of 47,999 against 48,000 leaves a derived rate above 0, so there
  # is no warning.
  test "the panel shows the yearly income the savings rate applies to" do
    stub_income(annual_income: 48_000, annual_expenses: 47_999)

    get retirement_plan_url

    assert_select "p", text: /tracked income of \$48,000 a year/
    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.savings_rate_zero"))}/, count: 0
  end

  # Spending that meets tracked income clamps the derived rate to 0, so the
  # plan adds nothing. A saved rate is used as given, so it needs no warning.
  test "the panel warns when tracked spending leaves a derived savings rate of 0" do
    stub_income(annual_income: 48_000, annual_expenses: 48_000)
    get retirement_plan_url
    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.savings_rate_zero"))}/, count: 1

    RetirementPlan.create!(user: @user, savings_rate: BigDecimal("0.1"))
    get retirement_plan_url
    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.savings_rate_zero"))}/, count: 0
  end

  # With no tracked income the plan adds nothing whatever the rate, which
  # the spending warning would misstate.
  test "the panel says when no income is tracked" do
    stub_income(annual_income: 0, annual_expenses: 1_000)
    get retirement_plan_url

    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.no_tracked_income"))}/, count: 1
    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.savings_rate_zero"))}/, count: 0

    stub_income(annual_income: 1, annual_expenses: 0)
    get retirement_plan_url
    assert_select "p", text: /#{Regexp.escape(I18n.t("retirement_plans.inputs.no_tracked_income"))}/, count: 0
  end

  test "saving where the household lives shows each tax on its page" do
    patch retirement_plan_url, params: { retirement_plan: {
      birth_year: "1985", end_age: "95", retirement_date: "2045-06-30", tax_by_bracket: "1", tax_joint: "0", tax_state: "OH", tax_place: "OH/elsewhere", tax_local_rate_percent: "1.5"
    } }
    plan = RetirementPlan.find_by!(user: @user)
    assert_equal [ true, false, "OH", "OH/elsewhere", BigDecimal("0.015") ], [ plan.tax_by_bracket, plan.tax_joint, plan.tax_state, plan.tax_place, plan.tax_local_rate ]

    get planning_taxes_url
    assert_select "#retirement-plan-taxes [data-tax=local]"
    assert_select "[data-local-tax-missing]", count: 0

    plan.update!(tax_local_rate: nil)
    get planning_taxes_url
    assert_select "[data-local-tax-missing]", text: /Ohio/

    plan.update!(tax_place: nil)
    get planning_taxes_url
    assert_select "[data-local-tax-missing]", text: /Ohio/
  end

  test "every whole year of a plan opens on how its tax adds up" do
    plan, = plan_with_salary
    get tax_year_retirement_plan_url(year: 2040, plan_id: plan.id)
    assert_response :not_found

    plan.update!(tax_by_bracket: true, tax_state: "OH")
    plan.custom_milestones.create!(name: "Move", preset: "move", tax_state: "TX", criteria_attributes: [ { subject: "year", operator: "in", year: 2040 } ])
    get planning_taxes_url
    assert_select "#plan-tax-years-table [data-year='2040'] a[data-turbo-frame=modal]"
    assert_select "#retirement-plan-taxes [data-tax=state]", text: /#{I18n.t("retirement_plans.taxes.state")}/

    get tax_year_retirement_plan_url(year: 2039, plan_id: plan.id)
    assert_response :success
    assert_select "#plan-tax-year[data-year='2039']", text: /Ohio/
    assert_select "#plan-tax-year [data-brackets]"
    assert_select "#plan-tax-year a[href*='year=2040']"
    get tax_year_retirement_plan_url(year: 2040, plan_id: plan.id)
    assert_select "#plan-tax-year", { text: /Ohio/, count: 0 }

    patch preview_retirement_plan_url, params: { topic: "taxes", retirement_plan: { tax_joint: "1" } }
    assert_select "#plan-tax-years-table"
    assert_select "#plan-tax-years-table a", { count: 0 }, "leads to the saved plan"
  end

  test "a plan with its own rates shows no table of taxes, and is offered one" do
    get planning_taxes_url
    assert_select "#retirement-plan-taxes", count: 0

    get planning_taxes_url
    assert_select "select[name='retirement_plan[tax_place]'] option[data-state=OH]", text: "Columbus"
  end

  test "what a plan takes for granted has pages of its own, which keep to themselves" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)

    get planning_growth_url
    assert_select "nav a[aria-current=page][href='#{planning_growth_path}']"
    assert_select "input[name='retirement_plan[inflation_rate_percent]']"
    assert_select "input[name='retirement_plan[return_volatility_percent]']", count: 0
    assert_select "#retirement-planner-table", count: 0

    patch preview_retirement_plan_url(plan_id: plan.id, topic: "growth"), params: { retirement_plan: { inflation_rate_percent: "4" } }
    assert_select "[data-chart-compared]"
    assert_select "template[data-plan-inputs-target=text]", count: 0
    assert_select "[data-plan-inputs-target=estimates]"
    assert_select "#retirement-planner-table", count: 0

    patch retirement_plan_url(plan_id: plan.id, topic: "growth"), params: { retirement_plan: { inflation_rate_percent: "4" } }
    assert_redirected_to planning_growth_path
    assert_equal BigDecimal("0.04"), plan.reload.inflation_rate

    get planning_chance_url
    assert_select "input[name='retirement_plan[return_volatility_percent]']"
  end

  test "flexible withdrawals are optional and validated independently of growth rates" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
    get planning_chance_url
    assert_select "input[name='retirement_plan[withdrawal_cut_percent]']"
    url = retirement_plan_url(plan_id: plan.id, topic: "chance")
    patch url, params: { retirement_plan: { withdrawal_cut_percent: "15" } }
    assert_redirected_to planning_chance_path
    assert_equal 0.15.to_d, plan.reload.withdrawal_cut
    assert_not plan.growth_by_type?
    patch url, params: { retirement_plan: { withdrawal_cut_percent: "101" } }
    assert_response :unprocessable_entity
    assert_equal 0.15.to_d, plan.reload.withdrawal_cut
    patch url, params: { retirement_plan: { withdrawal_cut_percent: "0" } }
    assert_predicate plan.reload.withdrawal_cut, :zero?
  end

  test "advanced allocation previews, saves partial updates and switches back to simple rates" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 100)
    get planning_growth_url
    assert_select "#plan-glide-path:not([checked])"
    assert_select "[data-glide-path-target=editor][hidden]"
    fields = { retirement_plan: { allocation: { enabled: "1", stock_growth: "6", start_stocks: "70" } } }
    patch preview_retirement_plan_url(plan_id: plan.id, topic: "growth"), params: fields
    assert_response :success
    assert_not plan.reload.allocation.enabled?
    patch retirement_plan_url(plan_id: plan.id, topic: "growth"), params: fields
    assert_redirected_to planning_growth_path
    assert plan.reload.allocation.enabled?
    patch retirement_plan_url(plan_id: plan.id, topic: "growth"), params: { retirement_plan: { allocation: { start_bonds: "60" } } }
    assert_response :unprocessable_entity
    assert_equal "15", plan.reload.allocation.settings["start_bonds"]
    patch retirement_plan_url(plan_id: plan.id, topic: "growth"), params: { retirement_plan: { allocation: { enabled: "0" } } }
    assert_not plan.reload.allocation.enabled?
    assert_equal "6", plan.allocation.settings["stock_growth"]
  end

  test "saving writes the signed-in user's plan, in fractions, and nobody else's" do
    others = RetirementPlan.create!(user: @other, safe_withdrawal_rate: BigDecimal("0.03"))

    assert_difference "RetirementPlan.count", 1 do
      patch retirement_plan_url, params: { retirement_plan: {
        safe_withdrawal_rate_percent: "3.5", expected_annual_return_percent: "6",
        savings_rate_percent: "", retirement_date: "2045-06-30",
        return_volatility_percent: "15", success_target_percent: "85"
      } }
    end

    plan = RetirementPlan.find_by!(user: @user)
    assert_equal [ BigDecimal("0.035"), BigDecimal("0.06"), nil, Date.new(2045, 6, 30), BigDecimal("0.15"), BigDecimal("0.85") ],
                 plan.values_at(:safe_withdrawal_rate, :expected_annual_return, :savings_rate, :retirement_date, :return_volatility, :success_target)
    assert_equal BigDecimal("0.03"), others.reload.safe_withdrawal_rate
  end

  # Two first saves at once (a double submit) race on the one-plan-per-user
  # index; the loser saves onto the plan the winner created.
  test "a first save that loses the race for the plan saves onto the winner's" do
    winner = RetirementPlan.create!(user: @user, end_age: 90)
    RetirementPlan.stubs(:for).returns(RetirementPlan.new(user: @user))

    assert_no_difference "RetirementPlan.count" do
      patch retirement_plan_url, params: { retirement_plan: { end_age: "85" } }
    end

    assert_redirected_to retirement_plan_path
    assert_equal 85, winner.reload.end_age
  end

  # A double submit of a saved plan would otherwise leave the union of both
  # requests' funding accounts: the second save has to wait for the first.
  test "a save of a saved plan locks its row before writing to it" do
    RetirementPlan.create!(user: @user, end_age: 90)

    statements = capture_sql { patch retirement_plan_url, params: { retirement_plan: { end_age: "85" } } }

    assert_redirected_to retirement_plan_path
    locked = statements.index { |sql| sql.match?(/FROM "retirement_plans".*FOR UPDATE/) }
    updated = statements.index { |sql| sql.start_with?('UPDATE "retirement_plans"') }
    assert locked && updated && locked < updated, "expected the row lock before the update, got lock at #{locked.inspect}, update at #{updated.inspect}"
  end

  # Converting the assets can fetch a missing exchange rate from the
  # provider, which must not run while the plan's row is locked.
  test "a save converts the assets before it takes the plan's lock" do
    RetirementPlan.create!(user: @user, end_age: 90)
    account = @user.family.accounts.create!(owner: @user, accountable: Depository.new, name: "Euro savings", currency: "EUR", balance: 1_000)
    Balance.create!(account: account, date: Date.current, balance: 1_000, currency: "EUR")
    events = []
    # The lookup that falls through to the provider when no rate is stored.
    ExchangeRate.stubs(:find_or_fetch_rate).with { events << :rate_lookup }.returns(nil)

    capture_sql(events) { patch retirement_plan_url, params: { retirement_plan: { end_age: "85" } } }

    fetched = events.index(:rate_lookup)
    locked = events.index { |event| event.is_a?(String) && event.match?(/FROM "retirement_plans".*FOR UPDATE/) }
    assert fetched && locked && fetched < locked, "expected the rate lookup before the row lock, got lookup at #{fetched.inspect}, lock at #{locked.inspect}"
  end

  test "a user id in the request is ignored" do
    patch retirement_plan_url, params: { retirement_plan: { user_id: @other.id, safe_withdrawal_rate_percent: "5" } }

    assert_equal @user, RetirementPlan.find_by!(safe_withdrawal_rate: BigDecimal("0.05")).user
    assert_nil RetirementPlan.find_by(user: @other)
  end

  test "an invalid setting is refused and nothing is written" do
    [ { safe_withdrawal_rate_percent: "0" }, { savings_rate_percent: "abc" }, { end_age: "30" } ].each do |params|
      assert_no_difference "RetirementPlan.count" do
        patch retirement_plan_url, params: { retirement_plan: params }
      end
      assert_response :unprocessable_entity
    end
  end

  test "saving the planner settings stores them in their units and seeds the streams once" do
    account = @user.family.accounts.create!(owner: @user, accountable: Depository.new, name: "Seed checking", currency: "USD", balance: 1)
    create_transaction(account: account, date: Date.current.beginning_of_month - 1.month, amount: 2_000)

    patch retirement_plan_url, params: { retirement_plan: {
      birth_year: "1980", end_age: "85", inflation_rate_percent: "2.5", mode: "fire"
    } }
    plan = RetirementPlan.find_by!(user: @user)

    assert_equal [ 1980, 85, BigDecimal("0.025"), "fire" ], [ plan.birth_year, plan.end_age, plan.inflation_rate, plan.mode ]
    assert plan.streams.exists?(source: "seeded_living_costs")
    assert_no_difference "RetirementPlan::Stream.count" do
      patch retirement_plan_url, params: { retirement_plan: { end_age: "86" } }
    end
  end

  test "a failure while seeding leaves the settings unsaved too" do
    RetirementPlan.create!(user: @user, end_age: 90)
    RetirementPlan.any_instance.stubs(:seed_living_costs).raises(RuntimeError, "seeding failed")

    assert_raises(RuntimeError) do
      patch retirement_plan_url, params: { retirement_plan: { birth_year: "1980", end_age: "85" } }
    end

    plan = RetirementPlan.find_by!(user: @user)
    assert_equal [ nil, 90, nil ], [ plan.birth_year, plan.end_age, plan.streams_seeded_on ]
  end

  # A seeded plan skips seeding, so only the rollback stands between an
  # invalid change and a redirect.
  test "an invalid change to a seeded plan is refused and not saved" do
    RetirementPlan.create!(user: @user, end_age: 90, streams_seeded_on: Date.current)

    patch retirement_plan_url, params: { retirement_plan: { end_age: "30", birth_year: "1980" } }

    assert_response :unprocessable_entity
    assert_equal [ 90, nil ], RetirementPlan.find_by!(user: @user).values_at(:end_age, :birth_year)
  end

  test "changes to the plan and its lines are drawn against the saved plan, and saved nowhere" do
    plan, salary = plan_with_salary

    patch preview_retirement_plan_url(plan_id: plan.id), params: { retirement_plan: { retirement_age: "57" }, streams: { salary.id => { amount: "90000" } } }

    assert_response :success
    assert_select "turbo-frame#retirement-plan-outlook" do
      assert_select "[role=slider][data-chart-marker=retirement][aria-valuenow='57']"
      assert_select "[data-chart-compared]"
      assert_select "[data-figure-before]"
      assert_select "#retirement-planner-table tr[data-year='2042']:not([data-retired]) + tr[data-year='2043'][data-retired]"
      # The chart with its range is of the saved plan.
      assert_select "#retirement-planner-chart-frame[src]", count: 0
      assert_select "template[data-key='stream-#{salary.id}-amount']"
    end
    assert_includes response.body, "$90,000"
    assert_equal [ Date.new(2045, 6, 30), 120_000 ], [ plan.reload.retirement_date, salary.reload.annual_amount ]
  end

  test "with no change the plan is drawn as it is saved" do
    plan, = plan_with_salary

    patch preview_retirement_plan_url(plan_id: plan.id)

    assert_select "[data-chart-compared]", count: 0
    assert_select "[data-figure-before]", count: 0
    assert_select "#retirement-planner-chart-frame[src]"
  end

  test "a change that can't be says why, beside the plan as it is saved" do
    plan, salary = plan_with_salary

    patch preview_retirement_plan_url(plan_id: plan.id), params: { retirement_plan: { end_age: "30" }, streams: { salary.id => { amount: "0" } } }

    assert_response :success
    assert_select "[data-input-errors]", text: /Main job: /
    assert_select "[role=slider][aria-valuenow='60']"
  end

  test "keeping changes saves the plan and its lines together" do
    plan, salary = plan_with_salary

    patch retirement_plan_url(plan_id: plan.id), params: { retirement_plan: { retirement_age: "57", end_age: "95" }, streams: { salary.id => { amount: "90000", growth_rate_percent: "-1" } } }

    assert_redirected_to retirement_plan_path
    assert_equal [ Date.new(2042, 6, 30), 95 ], [ plan.reload.retirement_date, plan.end_age ]
    assert_equal [ 90_000, BigDecimal("-0.01") ], [ salary.reload.annual_amount, salary.growth_rate ]
  end

  test "one refused change keeps none of them, and says which" do
    plan, salary = plan_with_salary

    patch retirement_plan_url(plan_id: plan.id), params: { retirement_plan: { retirement_age: "57" }, streams: { salary.id => { amount: "0" } } }

    assert_response :unprocessable_entity
    assert_select "[data-input-errors]", text: /Main job: /
    assert_equal [ Date.new(2045, 6, 30), 120_000 ], [ plan.reload.retirement_date, salary.reload.annual_amount ]
  end

  test "a line of someone else's plan is neither drawn nor changed" do
    plan, = plan_with_salary
    others = RetirementPlan.create!(user: @other)
    theirs = others.streams.create!(kind: "expense", name: "Theirs", annual_amount: 5)

    patch retirement_plan_url(plan_id: plan.id), params: { streams: { theirs.id => { amount: "500" } } }
    assert_equal 5, theirs.reload.annual_amount

    patch preview_retirement_plan_url(plan_id: others.id), params: { retirement_plan: { end_age: "95" } }
    assert_response :not_found
  end

  test "a preview of a plan not saved yet saves none, and says what keeping it does" do
    assert_no_difference "RetirementPlan.count" do
      patch preview_retirement_plan_url, params: { retirement_plan: { birth_year: "1985", retirement_age: "60" } }
    end

    assert_select "[data-planner-needs='retirement_spending']", text: /#{Regexp.escape(I18n.t("retirement_plans.planner.needs.first_save"))}/
  end

  test "the panel opens on the tab its link names, and offers every line's numbers" do
    plan, salary = plan_with_salary

    get retirement_plan_url(plan_id: plan.id, tab: "income")

    assert_select "[role=tab][aria-selected=true]", text: I18n.t("retirement_plans.inputs.tabs.income")
    assert_select "template#plan-stream-picker", count: 1
    assert_select "[data-moment-menu-target=yearSlider]", count: 1
    assert_select "[data-stream-id] [data-moment-menu-target=picker]", count: 4
    # The salary is on the first tab too.
    assert_select "input[type=hidden][name='streams[#{salary.id}][amount]'][value='120000']", count: 2
    assert_select "input[type=hidden][name='streams[#{salary.id}][tax_rate_percent]'][value='25']", count: 1
  end

  test "a FIRE plan works out when to retire, so there is nothing to drag" do
    plan, = plan_with_salary
    plan.update!(mode: "fire")

    get retirement_plan_url

    assert_select "[role=slider]", count: 0
    assert_select "[data-plan-inputs-target=chosenAge][hidden]"
  end

  test "the months of birth can be set, a partner's only when the plan has one" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 1, 1), streams_seeded_on: Date.current)
    get retirement_plan_url
    assert_select "select[name='retirement_plan[birth_month]'] option[selected]", 0
    assert_select "select[name='retirement_plan[partner_birth_month]']", 0

    plan.update!(partner_birth_year: 1990)
    patch retirement_plan_url, params: { retirement_plan: { birth_month: "9", partner_birth_month: "4" } }
    assert_equal [ 9, 4 ], plan.reload.values_at(:birth_month, :partner_birth_month)

    get retirement_plan_url
    assert_select "select[name='retirement_plan[birth_month]'] option[selected]", text: "September"
    assert_select "select[name='retirement_plan[partner_birth_month]'] option[selected]", text: "April"
    assert_select "[data-text='less']", text: /Born Sep 1985/

    patch retirement_plan_url, params: { retirement_plan: { birth_month: "" } }
    assert_nil plan.reload.birth_month
  end

  private
    def plan_with_salary
      plan = RetirementPlan.create!(user: @user, birth_year: 1985, retirement_date: Date.new(2045, 6, 30), own_income: true, streams_seeded_on: Date.current)
      plan.streams.create!(kind: "expense", name: "Living costs", annual_amount: 40_000)
      [ plan, plan.streams.create!(kind: "income", income_type: "salary", name: "Main job", annual_amount: 120_000, tax_rate: BigDecimal("0.25"), end_at_retirement: true) ]
    end

    def capture_sql(statements = [])
      callback = ->(*, payload) { statements << payload[:sql] }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
      statements
    end

    def stub_income(annual_income:, annual_expenses:)
      RetirementPlan.any_instance.stubs(:annual_income).returns(BigDecimal(annual_income))
      RetirementPlan.any_instance.stubs(:annual_expenses).returns(BigDecimal(annual_expenses))
    end
end
