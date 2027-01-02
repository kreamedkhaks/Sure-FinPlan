require "test_helper"

class RetirementPlans::StreamsControllerTest < ActionDispatch::IntegrationTest
  PLANNED = { birth_year: 1985, retirement_date: Date.new(2050, 1, 1), own_income: true, streams_seeded_on: Date.new(2026, 1, 1) }.freeze

  setup do
    @user = users(:family_admin)
    @other = users(:family_member)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, @other ]).delete_all
    sign_in @user
    ensure_tailwind_build
  end

  test "regular expenses default to essential and save a validated flexible share" do
    plan = RetirementPlan.create!(**PLANNED, user: @user)
    stream = plan.streams.create!(name: "Groceries", kind: "expense", annual_amount: 6_000)
    assert_equal 0, stream.reload.flexible_percent
    get edit_retirement_plan_stream_url(stream, plan_id: plan.id), headers: { "Turbo-Frame" => "plan-section-item" }
    assert_select "turbo-frame#plan-section-item form#plan-line-form"
    assert_select "[data-step=flexibility]:not([open])"
    assert_select "details[open], [data-planner-chart]", 0
    get edit_retirement_plan_stream_url(stream, plan_id: plan.id)
    assert_select "select[name='retirement_plan_stream[flexibility]'] option[selected][value=essential]"
    url = retirement_plan_stream_url(stream, plan_id: plan.id)
    patch url, params: { retirement_plan_stream: { flexibility: "partial", flexible_percent: "25" } }
    assert_response :redirect
    assert_equal 25, stream.reload.to_simulation_stream(currency: stream.currency, date: Date.current).flexible_percent
    patch url, params: { retirement_plan_stream: { flexibility: "partial", flexible_percent: "101" } }
    assert_response :unprocessable_entity
    assert_equal 25, stream.reload.flexible_percent
    patch url, params: { retirement_plan_stream: { flexibility: "discretionary" } }
    assert_equal 100, stream.reload.flexible_percent
    patch url, params: { retirement_plan_stream: { frequency: "once", start_year: Date.current.year } }
    assert_nil stream.reload.flexible_percent
  end

  test "a user without preview access is turned away from the streams" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get new_retirement_plan_stream_url
    assert_redirected_to root_path

    assert_no_difference "RetirementPlan::Stream.count" do
      post retirement_plan_streams_url, params: { retirement_plan_stream: { kind: "expense", name: "x", annual_amount: 1 } }
    end
    assert_redirected_to root_path
    post preview_retirement_plan_streams_url, params: { retirement_plan_stream: { kind: "expense", name: "x", annual_amount: 1 } }
    assert_redirected_to root_path
  end

  test "a stream is added to the signed-in user's own plan, and listed on the planner" do
    assert_difference "RetirementPlan::Stream.count", 1 do
      post retirement_plan_streams_url, params: { retirement_plan_stream: {
        kind: "income", name: "State pension", annual_amount: "11000", start_year: "2047", indexed: "1"
      } }
    end
    assert_redirected_to planning_income_path

    stream = RetirementPlan.find_by!(user: @user).streams.sole
    assert_equal [ "income", BigDecimal("11000"), 2047, "manual" ], [ stream.kind, stream.annual_amount, stream.start_year, stream.source ]

    get retirement_plan_url
    assert_select "#retirement-plan-income [data-stream-id='#{stream.id}']", text: /State pension/
  end

  test "a salary's contributions are added, tried out, changed and removed with it" do
    account = @user.family.accounts.create!(name: "Workplace", currency: "USD", balance: 1_000, owner: @user, accountable: Investment.new(subtype: "401k"))
    plan = RetirementPlan.create!(user: @user, **PLANNED)
    salary = { kind: "income", name: "Pay", income_type: "salary", amount: "90000", amount_period: "year", tax_rate_percent: "20", end_anchor: "retirement" }
    added = { account_id: account.id, funding: "always", own_rate_percent: "8", employer_rate_percent: "4", limit_kind: "us" }

    post retirement_plan_streams_url, params: { retirement_plan_stream: { **salary, contributions_attributes: { "0" => added } } }
    stream = plan.streams.sole
    contribution = stream.contributions.sole
    assert_equal [ account.id, "always", "us", BigDecimal("0.08"), BigDecimal("0.04") ], contribution.values_at(:account_id, :funding, :limit_kind, :own_rate, :employer_rate)

    get edit_retirement_plan_stream_url(stream)
    assert_select "[data-contribution-form-target=list] [data-contribution-form-target=contribution]", count: 1
    assert_select "[data-contribution-accounts] button[data-contribution-form-account-param='#{account.id}']", text: /Workplace/

    removal = { contributions_attributes: { "0" => { id: contribution.id, _destroy: "1" } } }
    post preview_retirement_plan_streams_url, params: { id: stream.id, retirement_plan_stream: removal }
    assert_equal 1, stream.contributions.count
    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: removal }
    assert_equal 0, stream.contributions.count
  end

  test "a line opens on its step's page, and saving it goes back to the step it is now on" do
    stream = RetirementPlan.create!(user: @user, **PLANNED).streams.create!(kind: "expense", name: "Rent", annual_amount: 1000)

    get edit_retirement_plan_stream_url(stream)
    assert_select "turbo-frame#plan-section form#plan-line-form input[value=Rent]"
    assert_select "turbo-frame#plan-section-outlook [data-planner-chart]"
    assert_select "#planning-steps a[aria-current=page][href='#{planning_expenses_path}']", count: 1
    assert_select "#plan-spending [data-section-item]", count: 0

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { name: "Rent" } }
    assert_redirected_to planning_expenses_path
    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { kind: "one_off_income", start_year: 2040 } }
    assert_redirected_to planning_income_path
    delete retirement_plan_stream_url(stream)
    assert_redirected_to planning_income_path
  end

  test "a line of a plan that can't be drawn yet opens without a timeline or a chart" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "expense", name: "Rent", annual_amount: 1000)

    get edit_retirement_plan_stream_url(stream)

    assert_response :success
    assert_select "form#plan-line-form input[type=hidden][name='retirement_plan_stream[start_anchor]']"
    assert_select "[data-plan-timeline-years], [data-planner-chart]", count: 0
  end

  test "an amount sent back as it was shown keeps its value and its day" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "expense", name: "Rent", annual_amount: 10_000, amount_period: "month", valued_on: Date.new(2024, 1, 1))
    get edit_retirement_plan_stream_url(stream)
    assert_select "input[name='retirement_plan_stream[amount]'][value='833.33']"

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { name: "Flat", amount: "833.33", amount_period: "month" } }
    assert_equal [ "Flat", BigDecimal("10000"), Date.new(2024, 1, 1) ], stream.reload.then { [ _1.name, _1.annual_amount, _1.valued_on ] }

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { amount: "900", amount_period: "month" } }
    assert_equal [ BigDecimal("10800"), Date.current ], stream.reload.then { [ _1.annual_amount, _1.valued_on ] }
  end

  test "a change is drawn against the saved plan, and saved nowhere" do
    plan = RetirementPlan.create!(user: @user, **PLANNED)
    stream = plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000)
    plan.streams.create!(kind: "expense", name: "Food", annual_amount: 6_000)

    assert_no_changes -> { stream.reload.attributes } do
      patch preview_retirement_plan_stream_url(stream), params: { retirement_plan_stream: { amount: "2000", amount_period: "month", growth_rate_percent: "1" } }
    end

    assert_response :success
    assert_select "turbo-frame#plan-section-outlook", text: /#{I18n.t("planning.sections.spending.this_year")}\s+\$30K\s+Was \$18K/
    assert_select "[data-chart-compared]"
    assert_select "template[data-step=change]", text: "Inflation + 1%"
    assert_select "[data-section-item]", count: 0
  end

  test "a line still to be added is drawn before it is, name or not" do
    RetirementPlan.create!(user: @user, **PLANNED).streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000)

    assert_no_difference "RetirementPlan::Stream.count" do
      post preview_retirement_plan_streams_url, params: { retirement_plan_stream: { kind: "expense", name: "", amount: "5000", amount_period: "year" } }
    end

    assert_select "turbo-frame#plan-section-outlook", text: /\$17K\s+Was \$12K/
  end

  test "a change that can't be drawn says why beside the saved plan" do
    stream = RetirementPlan.create!(user: @user, **PLANNED).streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000, start_year: 2040)

    patch preview_retirement_plan_stream_url(stream), params: { retirement_plan_stream: { end_year: "2035" } }

    assert_response :success
    assert_select "turbo-frame#plan-section-outlook [data-planner-chart]"
    assert_select "turbo-frame#plan-section-outlook", text: /End year must be greater/
    assert_select "[data-chart-compared]", count: 0
  end

  test "new income starts as the type asked for" do
    get new_retirement_plan_stream_url(kind: "income", income_type: "pension")
    assert_select "select[name='retirement_plan_stream[preset]'] option[selected][value=pension]"

    get new_retirement_plan_stream_url(kind: "income", income_type: "lottery")
    assert_select "select[name='retirement_plan_stream[preset]'] option[selected][value=salary]"
  end

  test "a first stream that loses the race for the plan is added to the winner's" do
    winner = RetirementPlan.create!(user: @user)
    RetirementPlan.stubs(:for).returns(RetirementPlan.new(user: @user))

    assert_no_difference "RetirementPlan.count" do
      post retirement_plan_streams_url, params: { retirement_plan_stream: { kind: "expense", name: "Rent", annual_amount: "1000" } }
    end

    assert_redirected_to planning_expenses_path
    assert_equal [ "Rent" ], winner.streams.pluck(:name)
  end

  # A one-off is paid once, in its start year, so it shows that year alone.
  test "a one-off shows the year it is paid, and a recurring stream its span" do
    plan = RetirementPlan.create!(user: @user)
    one_off = plan.streams.create!(kind: "one_off", name: "New roof", annual_amount: 20_000, start_year: 2030, source: "manual")
    recurring = plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000, start_year: 2030, source: "manual")

    get retirement_plan_url

    assert_select "[data-stream-id='#{one_off.id}']", text: /#{Regexp.escape(I18n.t("retirement_plans.show.stream_once", year: 2030).upcase_first)}/
    assert_select "[data-stream-id='#{one_off.id}']", text: /#{Regexp.escape(I18n.t("retirement_plans.show.end_age"))}/, count: 0
    assert_select "[data-stream-id='#{recurring.id}']", text: /2030 to #{Regexp.escape(I18n.t("retirement_plans.show.end_age"))}/
  end

  # A one-off is paid once, so neither the form nor the planner calls its
  # amount yearly; a recurring stream says each year beside its span.
  test "an amount is not called yearly for a one-off" do
    get new_retirement_plan_stream_url
    assert_select "label", text: /a year/i, count: 0
    assert_select "p", text: I18n.t("planning.panel.amount_hint.spending")

    plan = RetirementPlan.create!(user: @user)
    one_off = plan.streams.create!(kind: "one_off", name: "New roof", annual_amount: 20_000, start_year: 2030, source: "manual")
    recurring = plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000, start_year: 2030, source: "manual")

    get retirement_plan_url

    assert_select "[data-stream-id='#{one_off.id}']", text: /a year|each year/i, count: 0
    assert_select "[data-stream-id='#{recurring.id}']", text: /each year/i
  end

  # Each amount in its own currency, whole units, and the fixed tag only on
  # a stream that does not rise with inflation.
  test "the planner lists each stream's amount in its own currency, and tags fixed ones" do
    ExchangeRate.stubs(:provider).returns(nil)
    plan = RetirementPlan.create!(user: @user)
    rent = plan.streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000, source: "manual")
    abroad = plan.streams.create!(kind: "expense", name: "Flat abroad", annual_amount: 10_000, currency: "EUR", source: "manual")
    loan = plan.streams.create!(kind: "expense", name: "Loan", annual_amount: 6_000, indexed: false, source: "manual")

    get retirement_plan_url

    { rent => "$12,000", abroad => "€10,000", loan => "$6,000" }.each do |stream, amount|
      assert_select "[data-stream-id='#{stream.id}'] p.privacy-sensitive", text: amount
    end
    fixed = I18n.t("retirement_plans.show.fixed")
    assert_select "[data-stream-id='#{loan.id}'] span", text: fixed
    [ rent, abroad ].each { |stream| assert_select "[data-stream-id='#{stream.id}'] span", text: fixed, count: 0 }
  end

  test "the form starts with the fields its line uses" do
    get new_retirement_plan_stream_url
    assert_select "select[name='retirement_plan_stream[frequency]'] option[selected][value=year]"
    assert_select "[data-retirement-stream-form-target='every'][hidden]"

    car = RetirementPlan.create!(user: @user).streams.create!(kind: "one_off", name: "Car", amount: "30000", start_year: 2030, every_years: 8)
    get edit_retirement_plan_stream_url(car)
    assert_select "select[name='retirement_plan_stream[frequency]'] option[selected][value=repeats]"
    assert_select "[data-retirement-stream-form-target='ends']:not([hidden])"
    assert_select "input[name='retirement_plan_stream[every_years]'][value='8']"
  end

  test "a line added from a dialog stays in it until it is saved" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985)
    dialog = { "Turbo-Frame" => "modal" }
    get choose_retirement_plan_streams_url(side: "spending"), headers: dialog
    assert_select "a[data-preset=travel][data-turbo-frame=modal]"

    get new_retirement_plan_stream_url(preset: "travel"), headers: dialog
    assert_select "turbo-frame#modal dialog #plan-line-form[data-turbo-frame=modal]" do
      assert_select "input[name='retirement_plan_stream[name]'][value=Travel]"
      assert_select "turbo-frame#plan-dialog-outlook"
    end
    assert_select "[data-section-outlook]", count: 0

    entered = { kind: "expense", preset: "travel", frequency: "year", name: "Trips", amount: "4000" }
    post preview_retirement_plan_streams_url, params: { retirement_plan_stream: entered }, headers: dialog
    assert_select "turbo-frame#plan-dialog-outlook template[data-step=time]"

    post retirement_plan_streams_url, params: { retirement_plan_stream: entered.merge(amount: "") }, headers: dialog
    assert_response :unprocessable_entity
    assert_select "turbo-frame#modal dialog #plan-line-form input[value=Trips]"

    post retirement_plan_streams_url, params: { retirement_plan_stream: entered }, headers: dialog
    assert_select "turbo-frame#modal turbo-stream[action=redirect][target='#{planning_expenses_path}']"
    assert_equal "Trips", plan.streams.sole.name
  end

  test "what can be added is offered by group, each filled in with what it usually is" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1985, birth_month: 4)
    get choose_retirement_plan_streams_url(side: "spending")
    assert_select "[data-plan-presets] a[data-preset=travel][href='#{new_retirement_plan_stream_path(preset: "travel", plan_id: plan.id)}']", text: /Travel/
    assert_select "[data-plan-presets] a[data-preset=salary], [data-plan-presets] a[data-preset=property_tax]", count: 0

    get new_retirement_plan_stream_url(preset: "medicare")
    assert_select "input[name='retirement_plan_stream[name]'][value=Medicare]"
    assert_select "input[name='retirement_plan_stream[start_year]'][value='2050']"
    assert_select "input[name='retirement_plan_stream[start_month]'][value='4']"

    # Retires once Medicare has started, so the dates would run backwards.
    plan.update!(retirement_date: Date.new(2050, 4, 1), streams_seeded_on: Date.current)
    plan.streams.create!(kind: "expense", name: "Living", annual_amount: 40_000)
    get new_retirement_plan_stream_url(preset: "marketplace")
    assert_response :success
    assert_select "input[name='retirement_plan_stream[end_year]'][value='2050']"
    assert_select "input[name='retirement_plan_stream[end_month]'][value='3']"
    assert_select "input[name='retirement_plan_stream[start_anchor]'][value='retirement']", count: 0
    assert_select "[data-preset=marketplace]", text: /#{I18n.t("retirement_plans.streams.form.insurance.from_now")}/

    get new_retirement_plan_stream_url(preset: "new_car")
    assert_select "select[name='retirement_plan_stream[frequency]'] option[selected][value=repeats]"
    assert_select "input[name='retirement_plan_stream[every_years]'][value='10']"
  end

  test "a line saved from its panel keeps what it was unless that is changed" do
    plan = RetirementPlan.create!(user: @user)
    trips = plan.streams.create!(kind: "expense", name: "Trips", annual_amount: 4_000, valued_on: 1.year.ago)
    entered = { kind: "expense", preset: "travel", frequency: "year", name: "Trips", amount: "4000" }

    patch retirement_plan_stream_url(trips), params: { retirement_plan_stream: entered }
    assert_nil trips.reload.preset

    # Its name no longer says what it is.
    patch retirement_plan_stream_url(trips), params: { retirement_plan_stream: entered.merge(name: "Japan", frequency: "once", start_year: "2031") }
    assert_equal [ "travel", "one_off", 4_000, 2031 ], [ trips.reload.preset, trips.kind, trips.annual_amount, trips.start_year ]
  end

  test "each way to enter an amount is saved and listed" do
    {
      { kind: "expense", amount: "2000", amount_period: "month", growth_rate_percent: "2" } => [ 24_000, "$2,000", "Each month, now to end of plan", "inflation + 2%" ],
      { kind: "one_off", amount: "30000", start_year: "2030", every_years: "8" } => [ 30_000, "$30,000", "Every 8 years, 2030 to end of plan", nil ],
      { kind: "one_off_income", amount: "150000", start_year: "2040" } => [ 150_000, "$150,000", "Once, 2040", nil ],
      { kind: "income", amount: "9000", growth_rate_percent: "-1.5" } => [ 9_000, "$9,000", "Other income · each year, now to end of plan", "inflation − 1.5%" ]
    }.each_with_index do |(entry, (yearly, shown, timing, growth)), index|
      post retirement_plan_streams_url, params: { retirement_plan_stream: entry.merge(name: "Line #{index}", indexed: "1") }
      assert_redirected_to entry[:kind].end_with?("income") ? planning_income_path : planning_expenses_path
      stream = RetirementPlan.find_by!(user: @user).streams.find_by!(name: "Line #{index}")
      assert_equal yearly, stream.annual_amount

      get retirement_plan_url
      assert_select "[data-stream-id='#{stream.id}'] p.privacy-sensitive", text: shown
      assert_select "[data-stream-id='#{stream.id}']", text: /#{Regexp.escape(timing)}/
      assert_select "[data-stream-id='#{stream.id}']", text: /#{Regexp.escape(growth)}/ if growth
    end
  end

  # A one-off is paid once, so a To year typed in for one is not kept, and
  # cannot refuse the save.
  test "a one-off saves without the To year typed in for it" do
    assert_difference("RetirementPlan::Stream.count", 1) do
      post retirement_plan_streams_url, params: { retirement_plan_stream: {
        kind: "one_off", name: "New roof", annual_amount: "20000", start_year: "2045", end_year: "2041"
      } }
    end

    assert_equal [ 2045, nil ], RetirementPlan.find_by!(user: @user).streams.sole.then { [ _1.start_year, _1.end_year ] }
  end

  test "an invalid stream is refused and nothing is written, not even the plan" do
    assert_no_difference [ "RetirementPlan::Stream.count", "RetirementPlan.count" ] do
      post retirement_plan_streams_url, params: { retirement_plan_stream: { kind: "expense", name: "", annual_amount: "0" } }
    end

    assert_response :unprocessable_entity
  end

  test "another user's stream cannot be opened, changed or deleted" do
    others = RetirementPlan.create!(user: @other).streams.create!(kind: "expense", name: "Theirs", annual_amount: 5, source: "manual")

    get edit_retirement_plan_stream_url(others)
    assert_response :not_found
    patch retirement_plan_stream_url(others), params: { retirement_plan_stream: { annual_amount: "1" } }
    assert_response :not_found
    delete retirement_plan_stream_url(others)
    assert_response :not_found
    patch preview_retirement_plan_stream_url(others), params: { retirement_plan_stream: { annual_amount: "1" } }
    assert_response :not_found

    assert_equal BigDecimal("5"), others.reload.annual_amount
  end

  # The simulation leaves seeded spending out before retirement, since the
  # contribution already nets today's spending. A seeded stream turned into
  # something else is the user's own line, so it must count from its start.
  test "a seeded stream whose type is changed counts before retirement" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1980, retirement_date: Date.new(2045, 1, 1))
    stream = plan.streams.create!(kind: "expense", source: "seeded_living_costs", name: "Living costs", annual_amount: 30_000)
    # Spending from retirement, so the plan still has some to fund once the
    # seeded stream becomes income, without touching the years before.
    plan.streams.create!(kind: "expense", name: "Retired", annual_amount: 1_000, start_year: 2045)
    RetirementPlan.any_instance.stubs(:projection).returns(stub(annual_contribution: 0))
    next_year = Date.current.year + 1

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { kind: "income", annual_amount: "12000", start_year: next_year.to_s } }

    assert_redirected_to planning_income_path
    assert_equal [ "income", "seeded_living_costs" ], [ stream.reload.kind, stream.source ]
    paid_in = ->(sim) { sim.rows.find { |row| row.year == next_year }.contribution }
    with_pension = paid_in.call(RetirementPlan.find(plan.id).simulation(as_of: Date.current))
    stream.destroy!
    assert_operator with_pension - paid_in.call(RetirementPlan.find(plan.id).simulation(as_of: Date.current)), :>=, 12_000
  end

  test "a seeded stream whose type is changed and changed back is seeded again" do
    plan = RetirementPlan.create!(user: @user, birth_year: 1980, retirement_date: Date.new(2045, 1, 1))
    stream = plan.streams.create!(kind: "expense", source: "seeded_living_costs", name: "Living costs", annual_amount: 30_000)
    RetirementPlan.any_instance.stubs(:projection).returns(stub(annual_contribution: 0))
    next_year = Date.current.year + 1
    paid_in = -> { RetirementPlan.find(plan.id).simulation(as_of: Date.current).rows.find { |row| row.year == next_year }.contribution }
    never_changed = paid_in.call

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { kind: "income" } }
    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { kind: "expense" } }

    assert_equal [ "expense", "seeded_living_costs" ], [ stream.reload.kind, stream.source ]
    assert_equal never_changed, paid_in.call
  end

  test "an edit that keeps the type leaves a seeded stream seeded" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "expense", source: "seeded_loan", name: "Car loan", annual_amount: 6_000, indexed: false)

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { kind: "expense", annual_amount: "7000" } }

    assert_equal [ BigDecimal("7000"), "seeded_loan" ], [ stream.reload.annual_amount, stream.source ]
  end

  # The FI number is built from the last 12 months' spending, while the
  # streams drive the year-by-year path, so editing a stream moves one and
  # not the other. The planner says so wherever streams are listed.
  test "the planner explains the FI number is from recent spending, not the streams" do
    explainer = I18n.t("retirement_plans.show.spending_explainer.tracked")

    get retirement_plan_url
    assert_select "p", text: explainer, count: 0

    RetirementPlan.create!(user: @user).streams.create!(kind: "expense", name: "Rent", annual_amount: 12_000, source: "manual")
    get retirement_plan_url
    assert_select "p", text: explainer
  end

  test "a salary is asked for before tax, until retirement, carrying the plan's raises over" do
    plan = RetirementPlan.create!(user: @user, pay_growth_rate: "0.02", part_time_share: "0.5", part_time_from: 2035, part_time_to: 2036)

    get new_retirement_plan_stream_url(plan_id: plan.id, kind: "income")

    assert_select "select[name='retirement_plan_stream[preset]'] option[selected][value=salary]"
    assert_select "input[name='retirement_plan_stream[end_anchor]'][value=retirement]"
    assert_select "input[name='retirement_plan_stream[tax_rate_percent]']:not([value])"
    assert_select "input[name='retirement_plan_stream[growth_rate_percent]'][value='2']"
    assert_select "input[name='retirement_plan_stream[part_time_from]'][value='2035']"
    assert_select "select[name='retirement_plan_stream[preset]'] optgroup", 4
    assert_select "p,div", text: /#{Regexp.escape(I18n.t("retirement_plans.streams.form.salary_switches_plan"))}/
  end

  test "a salary has the plan go by its own income, with spending to start from" do
    RetirementPlan.any_instance.expects(:seed_living_costs)

    post_salary(tax_rate_percent: "30")

    plan = RetirementPlan.find_by!(user: @user)
    assert plan.own_income?
    assert_not_nil plan.streams_seeded_on
    get retirement_plan_url
    assert_select "#retirement-plan-income [data-stream-id]", text: /Main job/
    assert_select "p", text: I18n.t("retirement_plans.show.income_explainer.own")
    assert_select "input[name='retirement_plan[savings_rate_percent]']", 0
  end

  test "a refused salary leaves the plan as it was" do
    plan = RetirementPlan.create!(user: @user)

    assert_no_difference("RetirementPlan::Stream.count") { post_salary(tax_rate_percent: "") }

    assert_response :unprocessable_entity
    assert_not plan.reload.own_income?
    assert_nil plan.streams_seeded_on
  end

  test "a pension leaves a plan on the tracked income" do
    post_salary(income_type: "pension", tax_rate_percent: "")

    assert_not RetirementPlan.find_by!(user: @user).own_income?
  end

  test "a line changed into a salary has the plan go by its own income too" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "income", name: "Job", annual_amount: 50_000)

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { income_type: "salary", tax_rate_percent: "0" } }

    assert stream.retirement_plan.reload.own_income?
  end

  test "a user's own stream can be changed and deleted" do
    stream = RetirementPlan.create!(user: @user).streams.create!(kind: "expense", name: "Mine", annual_amount: 5, source: "manual")

    get edit_retirement_plan_stream_url(stream)
    assert_response :success

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { annual_amount: "7" } }
    assert_equal BigDecimal("7"), stream.reload.annual_amount

    patch retirement_plan_stream_url(stream), params: { retirement_plan_stream: { annual_amount: "0" } }
    assert_response :unprocessable_entity
    assert_equal BigDecimal("7"), stream.reload.annual_amount

    assert_difference "RetirementPlan::Stream.count", -1 do
      delete retirement_plan_stream_url(stream)
    end
  end


  test "part-time years are set to start with a milestone" do
    plan = RetirementPlan.create!(user: users(:family_admin), birth_year: 1985, retirement_date: Date.new(2050, 1, 1), own_income: true, streams_seeded_on: Date.current)
    milestone = plan.custom_milestones.new(name: "Baby", icon: "baby")
    milestone.criteria.build(subject: "year", operator: "in", year: Date.current.year + 4)
    milestone.save!
    pay = plan.streams.create!(kind: "income", income_type: "salary", name: "Pay", annual_amount: 90_000)

    patch retirement_plan_stream_url(pay), params: { retirement_plan_stream: { part_time_share_percent: "60", part_time_from_anchor: milestone.id, part_time_to_anchor: "", part_time_to: Date.current.year + 9 } }
    assert_redirected_to planning_income_path
    assert_equal [ milestone.id, nil, Date.current.year + 9 ], pay.reload.values_at(:part_time_from_milestone_id, :part_time_from, :part_time_to)

    get edit_retirement_plan_stream_url(pay)
    assert_select "[data-step-text=part_time]", text: "60% pay Baby to #{Date.current.year + 9}"
    assert_select "input[name='retirement_plan_stream[part_time_from_anchor]'][value='#{milestone.id}']"
    assert_select "#retirement_plan_stream_part_time_from_chosen", text: "Baby"
  end

  private

    def post_salary(**attributes)
      post retirement_plan_streams_url, params: { retirement_plan_stream: {
        kind: "income", income_type: "salary", name: "Main job", amount: "5000", amount_period: "month", end_anchor: "retirement", indexed: "1", **attributes
      } }
    end
end
