require "test_helper"

class RetirementPlan::SetupTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @as_of = Date.new(2026, 3, 1)
  end

  test "the first setup makes the user's main plan with its own income and spending" do
    setup = build(salary: "100000", contribution_percent: "10", match_percent: "4", tax_rate_percent: "25")

    assert setup.save, setup.errors.full_messages.to_sentence

    plan = @user.retirement_plans.sole
    assert plan.main?
    assert plan.own_income?
    assert_equal [ 1986, 90, Date.new(2046, 1, 1) ], [ plan.birth_year, plan.end_age, plan.retirement_date ]

    pay = plan.streams.find_by!(income_type: "salary")
    assert_equal [ 100_000, 0.25.to_d, 0.1.to_d, 0.04.to_d ], [ pay.annual_amount, pay.tax_rate, pay.contribution_rate, pay.employer_rate ]
    assert pay.end_at_retirement?
    assert_equal 36_000, plan.streams.find_by!(name: I18n.t("retirement_plans.streams.seeded.living_costs")).annual_amount
  end

  test "only the year of birth has to be answered" do
    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of)
    assert_not setup.save
    assert_match(/Year of birth/, setup.errors.full_messages.to_sentence)

    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, you: { birth_year: "1986" })
    assert setup.save, setup.errors.full_messages.to_sentence
    assert_equal RetirementPlan::Setup::Person::TYPICAL[:salary], salary_of(setup).annual_amount
    assert_equal Date.new(2051, 1, 1), setup.plan.retirement_date
  end

  test "someone who has not said whether they work counts as working" do
    person = build(work_status: "").you

    assert person.valid?
    assert person.works?
  end

  test "typical figures are only for a family that uses the dollar" do
    @user.family.update!(currency: "EUR")
    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, you: { birth_year: 1986 })

    assert_nil setup.you.estimate(:salary)
    assert_nil setup.you.benefit_from_pay
    assert_nil salary_of(setup)
    assert setup.valid?
  end

  test "an explicit zero is not replaced with an estimate" do
    setup = build(salary: "0", expenses: { unallocated: "0" }, match_percent: "0")

    assert_nil salary_of(setup)
    assert_empty setup.plan.streams.select { |line| line.kind == "expense" && line.source == "manual" }
  end

  test "expenses start from the budget, a line for each category" do
    budget_for(food_and_drink: 900, subcategory: 200, one: 300, total: 1_500)
    setup = build(expenses: { categories(:one).id.to_sym => "450" })

    assert_equal :budget, setup.expense_basis
    assert_equal [ [ categories(:food_and_drink).name, 900 ], [ categories(:one).name, 300 ], [ I18n.t("planning.setups.expenses.unallocated.label"), 300 ] ],
                 setup.expense_lines.map { |line| [ line.name, line.estimate ] }
    assert_equal categories(:subcategory).name, setup.expense_lines.first.hint
    assert_equal 900 + 450 + 300, setup.spending_total
    assert_equal [ 900, 450, 300 ].map { |month| month * 12 }, spending_of(setup).map(&:annual_amount)
  end

  test "a budget with only a total is one line" do
    line = build(expenses: {}).expense_lines.sole

    assert_equal [ I18n.t("retirement_plans.streams.seeded.living_costs"), 5_000 ], [ line.name, line.estimate ]
  end

  test "the budget is this month's, else the nearest one set" do
    past, now, ahead = [ -2, 0, 1 ].map do |months|
      start = @as_of + months.months
      @user.family.budgets.create!(start_date: start, end_date: start.end_of_month, currency: "USD", budgeted_spending: 1_000)
    end
    assert_equal now, build.expense_budget

    now.update!(budgeted_spending: nil)
    assert_equal ahead, build.expense_budget

    ahead.update!(currency: "EUR")
    assert_equal past, build.expense_budget
  end

  test "a personal budget comes before the household's" do
    @user.family.update!(personal_budgets: true)
    own = @user.family.budgets.create!(user: @user, start_date: @as_of - 5.months, end_date: (@as_of - 5.months).end_of_month, currency: "USD", budgeted_spending: 1_000)
    @user.family.budgets.create!(user: users(:family_member), start_date: @as_of, end_date: @as_of.end_of_month, currency: "USD", budgeted_spending: 2_000)
    assert_equal own, build.expense_budget

    own.destroy
    assert_equal budgets(:one), build.expense_budget
  end

  test "budgeted loan repayments, saving and tax start at zero, and say why" do
    categories(:subcategory).update!(name: "Rent/Mortgage")
    categories(:one).update!(name: "Investments")
    budget_for(food_and_drink: 2_000, subcategory: 1_600, one: 500, total: 2_500)

    paid_off = build(expenses: {})
    paid_off.stubs(:loans).returns([])
    assert_equal [ 2_000, 0 ], paid_off.expense_lines.map(&:estimate)

    owing = build(expenses: {})
    owing.stubs(:loans).returns([ { account: stub(accountable: stub(subtype: "mortgage")), annual_amount: 1_600 * 12, currency: "USD" } ])
    assert_equal [ [ categories(:food_and_drink).name, 400, nil ], [ "Rent/Mortgage", 0, :loan ], [ "Investments", 0, :saving ] ].to_set,
                 owing.expense_lines.map { |line| [ line.name, line.estimate.to_i, line.left_out ] }.to_set
  end

  # 0.89% and 0.5% of 550,000 are 408 and 229 a month.
  test "tax and insurance in a budgeted mortgage payment are lines of the home" do
    categories(:one).update!(name: "Mortgage")
    { 2_000 => [ 256, 144 ], 9_000 => [ 408, 229 ], 1_605 => [] }.each do |paid, expected|
      Budget.destroy_all
      budget_for(food_and_drink: 900, one: paid, total: 900 + paid)
      setup = build(expenses: {})
      setup.stubs(:loans).returns([ { account: stub(accountable: stub(subtype: "mortgage")), annual_amount: 1_600 * 12, currency: "USD" } ])

      assert_equal expected, setup.expense_lines.select(&:home_cost).map(&:estimate)
    end
  end

  test "an owner starts with what a home like theirs costs, tied to it" do
    Budget.destroy_all
    lines = spending_of(build(expenses: { home_insurance: "300" }, state: "TX")).select(&:home_cost)

    # 1.38% and 1% of 550,000.
    assert_equal({ "property_tax" => 633, "insurance" => 300, "upkeep" => 458 }, lines.to_h { |line| [ line.home_cost, line.amount.to_i ] })
    assert_equal({ "property_tax" => BigDecimal("0.0138"), "insurance" => nil, "upkeep" => BigDecimal("0.01") }, lines.to_h { |line| [ line.home_cost, line.home_rate ] })
    assert_equal [ [ accounts(:property), "seeded_home" ] ], lines.map { |line| [ line.account, line.source ] }.uniq

    assert build(expenses: {}).save
    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal [ [ "insurance", 0.005 ], [ "property_tax", 0.0089 ], [ "upkeep", 0.01 ] ], spending_of(later).select(&:home_cost).map { |line| [ line.home_cost, line.home_rate ] }.sort
  end

  test "someone who rents is asked for rent the budget does not have" do
    accounts(:property).update!(subtype: "investment_property")
    budget_for(one: 500, total: 500)
    assert_equal [ [ "rent", 0 ], [ categories(:one).id, 500 ] ], build.expense_lines.map { |line| [ line.key, line.estimate ] }

    categories(:one).update!(name: "Rent")
    assert_equal [ categories(:one).id ], build.expense_lines.map(&:key)
  end

  test "without a budget expenses are typical of the household" do
    Budget.destroy_all
    alone = build(expenses: { groceries: "300" })

    assert_equal :typical, alone.expense_basis
    keys = alone.expense_lines.map(&:key)
    assert_includes keys, "home_upkeep"
    assert_not_includes keys, "rent"
    assert_equal 300, alone.expense_figure(alone.expense_lines.find { |line| line.key == "groceries" })
    assert_equal keys.size, spending_of(alone).size

    family = couple(expenses: {}, children: [ { birth_year: 2015 }, { birth_year: 1995 } ])
    assert_equal 3, family.household_size
    assert_operator family.spending_total, :>, build(expenses: {}).spending_total

    accounts(:property).update!(subtype: "investment_property")
    renting = build(expenses: {}).expense_lines.first
    assert_equal "rent", renting.key
    assert_operator renting.estimate, :>, 0

    @user.family.update!(currency: "EUR")
    assert_nil build.expense_basis
    assert_empty build(expenses: {}).expense_lines.filter_map(&:estimate)
  end

  test "without a budget a later plan starts from the main plan's lasting expenses" do
    Budget.destroy_all
    assert build(expenses: { groceries: "900" }).save
    main = @user.retirement_plans.sole
    main.streams.create!(kind: "expense", name: "Boat", annual_amount: 1_200, end_year: 2030, source: "manual")

    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal :main_plan, later.expense_basis
    assert_equal 900, later.expense_lines.find { |line| line.name == I18n.t("planning.setups.expenses.groceries.label") }.estimate
    assert_not_includes later.expense_lines.map(&:name), "Boat"
  end

  test "a year of birth put right in the setup is put right in every plan" do
    assert build.save
    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal 1986, later.you.birth_year

    assert RetirementPlan::Setup.new(user: @user, as_of: @as_of, you: { birth_year: "1988" }).save
    assert_equal [ 1988, 1988 ], @user.retirement_plans.reload.map(&:birth_year)

    assert RetirementPlan::Setup.new(user: @user, as_of: @as_of, you: { birth_year: "1988", birth_month: "5" }).save
    assert_equal [ [ 1988, 5 ] ], @user.retirement_plans.reload.map { |plan| [ plan.birth_year, plan.birth_month ] }.uniq
  end

  test "a month of birth sets the month they retire in, and is kept for everyone" do
    setup = couple(you: { birth_month: "9" }, partner: { birth_month: "4" }, children: [ { name: "Ada", birth_year: "2020", birth_month: "11" }, { name: "Bo", birth_year: "2022", birth_month: "13" } ])
    assert setup.save, setup.errors.full_messages.to_sentence

    plan = setup.plan.reload
    assert_equal [ Date.new(2046, 9, 1), 9, 4 ], [ plan.retirement_date, plan.birth_month, plan.partner_birth_month ]
    assert_equal [ 11, nil ], plan.children.map { |child| child["birth_month"] }

    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal [ 9, 4, 11 ], [ later.you.birth_month, later.partner.birth_month, later.children.first["birth_month"] ]
  end

  test "a benefit starts in the month they reach its age" do
    plan = build(birth_month: 9, salary: "100000", social_security_age: "67").plan
    benefit = ->(one) { one.streams.find { |line| line.income_type == "social_security" }.then { |line| [ line.start_year, line.start_month ] } }

    assert_equal [ 2053, 9 ], benefit.(plan)
    assert_equal [ 2053, nil ], benefit.(build(salary: "100000", social_security_age: "67").plan)
  end

  test "someone who retires later this year is paid until then" do
    assert_equal Date.new(2026, 9, 1), build(birth_year: 1966, birth_month: 9).plan.retirement_date
    assert_equal [ true, false ], [ 9, 2 ].map { |month| salary_of(build(birth_year: 1966, birth_month: month, salary: "100000")).present? }
  end

  test "brings answers out of range into it" do
    setup = build(tax_rate_percent: "80", contribution_percent: "140", retirement_age: 20, end_age: 200, social_security_age: 50)

    assert setup.valid?, setup.errors.full_messages.to_sentence
    assert_equal [ 50, 100 ], [ setup.figure(:tax_rate_percent), setup.you.figure(:contribution_percent) ]
    assert_equal [ 40, 120, 62 ], %i[retirement_age end_age social_security_age].map { |age| setup.you.age_figure(age) }
  end

  test "an employer that puts in more than the user is a match of over 100%" do
    pay = salary_of(build(contribution_percent: "4", match_percent: "6"))

    assert_in_delta 0.06, pay.employer_rate, 0.0001
    assert_equal 0, salary_of(build(contribution_percent: "0", match_percent: "6")).employer_rate
  end

  test "someone retired has stopped already and is asked for their benefit" do
    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, tax_rate_percent: "12", you: { birth_year: 1956, work_status: "retired", salary: "90000", social_security: "1500", pension: "400" })

    assert setup.save, setup.errors.full_messages.to_sentence
    assert_nil salary_of(setup)
    assert_equal Date.new(2026, 1, 1), setup.plan.retirement_date

    benefit, pension = %w[social_security pension].map { |type| setup.plan.streams.find_by!(income_type: type) }
    assert_equal [ 18_000, 2026, 0.12.to_d ], [ benefit.annual_amount, benefit.start_year, benefit.tax_rate ]
    assert_equal [ 4_800, nil ], [ pension.annual_amount, pension.start_year ]
  end

  test "a salary bonus follows changes in base pay and funds both sides of a contribution" do
    setup = build(salary: "100000", bonus: "10", bonus_kind: "percent", contribution_percent: "10", match_percent: "4", tax_rate_percent: "20")
    assert_equal 110_000, setup.you.pay
    assert_equal 11_000, setup.you.untaxed_pay
    assert setup.save, setup.errors.full_messages.to_sentence
    pay = setup.plan.streams.find_by!(income_type: "salary")
    assert_equal 10_000, pay.annual_bonus
    assert_not setup.plan.streams.exists?(income_type: "bonus")
    line = pay.to_simulation_stream(currency: "USD", date: @as_of)
    assert_in_delta 94_600, line.annual_amount
    assert_in_delta 11_000, line.annual_amount * line.contributions.sole.own
    assert_in_delta 4_400, line.annual_amount * line.contributions.sole.employer

    pay.update!(annual_amount: 120_000, include_bonus: false)
    assert_equal 12_000, pay.annual_bonus
    line = pay.to_simulation_stream(currency: "USD", date: @as_of)
    assert_in_delta 112_800, line.annual_amount
    assert_in_delta 12_000, line.annual_amount * line.contributions.sole.own
    assert_in_delta 4_800, line.annual_amount * line.contributions.sole.employer
    carried = RetirementPlan::Setup.start(user: @user, as_of: @as_of).you
    assert_equal [ "percent", 10, false ], [ carried.bonus_kind, carried.bonus, carried.include_bonus ]
  end

  test "excluding a bonus from contributions still counts it as wages under bracket taxes" do
    setup = build(salary: "100000", bonus: "20", include_bonus: false, contribution_percent: "10", match_percent: "5")
    assert_equal 10_000, setup.you.untaxed_pay
    line = salary_of(setup).to_simulation_stream(currency: "USD", date: @as_of)
    assert_in_delta 125_000, line.annual_amount
    assert_in_delta 120_000, line.annual_amount * line.treatment.counted_share
    assert_in_delta 10_000, line.annual_amount * line.treatment.untaxed_share
  end

  test "a fixed bonus is annual even on monthly pay and clears on a pension" do
    pay = salary_of(build(salary: "90000", bonus: "5000", bonus_kind: "amount"))
    pay.assign_attributes(amount: "8000", frequency: "month")
    assert pay.valid?
    assert_equal 96_000, pay.annual_amount
    assert_equal 5_000, pay.annual_bonus
    pay.preset = "pension"
    assert pay.valid?
    assert_equal 0, pay.bonus
  end

  test "someone on a break is paid from when they go back until they retire" do
    setup = build(work_status: "break", back_to_work_age: 43, bonus: "2000", bonus_kind: "amount")
    pay = salary_of(setup)

    assert_equal 1986 + 43, pay.start_year
    assert pay.end_at_retirement?
    assert_equal 2_000, pay.annual_bonus
    assert_equal 1, setup.plan.streams.count { |line| line.start_year == 1986 + 43 }

    assert_nil salary_of(build(work_status: "break", back_to_work_age: 60))
  end

  test "a benefit follows the salary and the age it is claimed at" do
    early, full = [ 62, 67 ].map { |age| build(salary: "80000", social_security_age: age, tax_rate_percent: "20").plan.streams.find { |line| line.income_type == "social_security" } }

    assert_equal 1986 + 62, early.start_year
    assert_in_delta full.annual_amount * 0.7, early.annual_amount, 1
    # No payroll tax on it.
    assert_equal 0.1235.to_d, full.tax_rate
  end

  test "a later plan keeps the main one as it is and starts from what it says" do
    build(salary: "100000", contribution_percent: "10", match_percent: "5", tax_rate_percent: "25").save
    main = @user.retirement_plans.sole
    main.update!(inflation_rate: 0.031, crypto_growth_rate_percent: "2")
    main.funding_links.create!(account: accounts(:depository))

    setup = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    you = setup.you
    assert setup.filled_in?
    assert_equal [ 100_000, 10, 5, 25, 60, 90 ], [ you.salary, you.contribution_percent, you.match_percent, setup.tax_rate_percent, you.retirement_age, you.end_age ]

    assert setup.save, setup.errors.full_messages.to_sentence
    plan = @user.retirement_plans.find_by!(name: "Plan 2")
    assert_not plan.main?
    assert_equal [ 0.031.to_d, 0.02.to_d ], [ plan.inflation_rate, plan.crypto_growth_rate ]
    assert_equal [ accounts(:depository).id ], plan.funding_links.map(&:account_id)

    third = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert third.save
    assert_equal "Plan 3", third.plan.name
  end

  test "a plan that follows transactions gives a later one nothing but the year of birth" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: @as_of)
    setup = RetirementPlan::Setup.start(user: @user, as_of: @as_of)

    assert_not setup.filled_in?
    assert_equal [ 1986, nil, nil ], [ setup.you.birth_year, setup.you.salary, setup.tax_rate_percent ]
  end

  test "a couple each have their own pay, benefit and years" do
    setup = couple(partner: { salary: "50000", retirement_age: 62, end_age: 95 })
    assert setup.save, setup.errors.full_messages.to_sentence

    plan = setup.plan.reload
    assert_equal [ "Sam", 1990 ], [ plan.partner_name, plan.partner_birth_year ]
    # The plan runs until the partner is 95, when the user would be 99.
    assert_equal 99, plan.end_age
    assert_equal Date.new(2046, 1, 1), plan.retirement_date

    stops = plan.custom_milestones.sole
    assert_equal [ "Sam stops working", 2052 ], [ stops.name, stops.criteria.sole.year ]
    pay = plan.streams.find_by!(earner: "partner", income_type: "salary")
    assert_equal [ stops.id, nil, "Salary (Sam)" ], [ pay.end_anchor, pay.end_year, pay.name ]

    benefits = plan.streams.where(income_type: "social_security").index_by(&:earner)
    assert_equal [ 2053, 2076 ], benefits["you"].values_at(:start_year, :end_year)
    assert_equal [ 2057, nil ], benefits["partner"].values_at(:start_year, :end_year)
  end

  test "the saved plan comes to what was shown while setting it up" do
    setup = couple(partner: { salary: "50000", retirement_age: 62 }, children: { "0" => { name: "Robin", birth_year: "2020" } })
    shown = RetirementPlan::Outlook.new(setup.plan, as_of: @as_of).simulation.rows.map { |row| row.end_value.round(2) }

    assert setup.save, setup.errors.full_messages.to_sentence
    saved = RetirementPlan::Outlook.new(RetirementPlan.find(setup.plan.id), as_of: @as_of).simulation.rows.map { |row| row.end_value.round(2) }
    assert_equal shown, saved
  end

  test "someone who does not work leaves the other's pay as the plan's" do
    setup = couple(you: { work_status: "retired" }, partner: { salary: "70000" })

    assert setup.valid?, setup.errors.full_messages.to_sentence
    assert_equal [ "partner" ], setup.plan.streams.select(&:salary?).map(&:earner)
    assert_equal Date.new(2026, 1, 1), setup.plan.retirement_date
    assert_operator setup.projection.annual_income, :>, 50_000
  end

  test "a partner stops, and a child grows up, in their month of birth" do
    setup = couple(partner: { salary: "50000", retirement_age: 62, birth_month: "4" }, children: [ { name: "Robin", birth_year: "2020", birth_month: "11" } ])
    pay = setup.plan.streams.find { |line| line.salary? && line.earner == "partner" }
    assert_equal [ 2052, 3 ], [ pay.end_year, pay.end_month ]

    assert setup.save
    assert_equal [ [ 2052, 4 ], [ 2020 + RetirementPlan::Setup::GROWN_AGE, 11 ] ].sort,
      setup.plan.custom_milestones.reload.map { |milestone| milestone.criteria.first.values_at(:year, :month) }.sort
    assert_equal 62, RetirementPlan::Setup.start(user: @user, as_of: @as_of).partner.retirement_age
  end

  test "a partner who was taken away again counts for nothing" do
    setup = couple(partner: { salary: "70000" }, with_partner: "")

    assert setup.valid?
    assert_nil setup.plan.partner_birth_year
    assert setup.plan.streams.none? { |line| line.earner == "partner" }
    assert_empty setup.moments
  end

  test "asks for a partner's year of birth" do
    setup = couple(partner: { birth_year: "" })

    assert_not setup.save
    assert_match(/Partner: Year of birth/, setup.errors.full_messages.to_sentence)
  end

  test "each child gives the plan a milestone, unless they are grown" do
    children = { "0" => { name: "Robin", birth_year: "2020" }, "1" => { name: "", birth_year: "2027" }, "2" => { name: "Old", birth_year: "1998" }, "3" => { name: "Nobody", birth_year: "" } }
    setup = build(children: children)

    assert setup.save, setup.errors.full_messages.to_sentence
    assert_equal({ "Robin turns 22" => 2042, "Child turns 22" => 2049 }, setup.plan.custom_milestones.to_h { |milestone| [ milestone.name, milestone.criteria.sole.year ] })
    assert_equal 3, setup.plan.children.size
  end

  test "a later plan starts with the same people" do
    couple(you: { salary: "90000" }, partner: { salary: "50000", retirement_age: 62, end_age: 95 }, children: { "0" => { name: "Robin", birth_year: "2020" } }).save

    setup = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert setup.with_partner
    assert_equal [ "Sam", 1990, 50_000, 62, 95 ], [ setup.partner.name, setup.partner.birth_year, setup.partner.salary, setup.partner.retirement_age, setup.partner.end_age ]
    assert_equal [ 60, 90 ], [ setup.you.retirement_age, setup.you.end_age ]
    assert_equal [ "Robin" ], setup.children.pluck("name")
    assert setup.save, setup.errors.full_messages.to_sentence
  end

  test "a married couple's tax is worked out together" do
    pays = { you: { salary: "150000" }, partner: { salary: "20000" } }
    together, apart = [ "1", "0" ].map { |married| couple(**pays, married: married, tax_rate_percent: nil).estimate(:tax_rate_percent) }

    assert_operator together, :<, apart
  end

  test "draws on the accounts left on, and on all of them when none is" do
    eligible = RetirementPlan.for(@user).eligible_funding_accounts.pluck(:id)
    off = eligible.index_with("0")

    kept = build(accounts: off.merge(eligible.first => "1"))
    assert_equal [ eligible.first ], kept.plan.funding_account_ids
    assert_empty build(accounts: off).plan.funding_links
    assert_empty build(accounts: eligible.index_with("1")).plan.funding_links
  end

  test "estimates tax from the salary and state until a rate is given" do
    texas, california = %w[TX CA].map { |state| build(salary: "90000", state: state, tax_rate_percent: nil) }

    assert_operator california.estimate(:tax_rate_percent), :>, texas.estimate(:tax_rate_percent)
    assert_equal texas.estimate(:tax_rate_percent), salary_of(texas).tax_rate_percent
    assert_operator build(salary: "200000", state: "TX").estimate(:tax_rate_percent), :>, texas.estimate(:tax_rate_percent)
    assert_equal 30, build(salary: "90000", state: "CA", tax_rate_percent: "30").figure(:tax_rate_percent)
    assert_not build(state: "ZZ").valid?
  end

  test "each type of account starts from a usual rate, shown after inflation" do
    setup = build
    assert_equal [ 3.9, -2.8, -2.9, 0 ], %i[brokerage cash crypto savings].map { |type| setup.real_growth(:"#{type}_growth_percent").round(1) }

    plan = setup.plan
    assert_equal [ 0.07.to_d, 0.03.to_d ], [ plan.expected_annual_return, plan.inflation_rate ]
    assert_equal({ cash: 0.001, savings: 0.03, retirement: 0.07, crypto: 0, property: 0.03 }, plan.growth_rates.symbolize_keys.transform_values(&:to_f))

    setup.brokerage_growth_percent = 5
    assert_equal 1.9, setup.real_growth(:brokerage_growth_percent).round(1)
  end

  test "a main plan from before growth was asked for leaves the usual rates" do
    RetirementPlan.create!(user: @user, birth_year: 1986, expected_annual_return: "0.05", inflation_rate: "0.02")

    assert_equal [ 0.07.to_d, 0.03.to_d ], RetirementPlan::Setup.start(user: @user, as_of: @as_of).plan.values_at(:expected_annual_return, :inflation_rate)
  end

  test "building the plan to show it saves nothing" do
    setup = build(salary: "100000", tax_rate_percent: "25", contribution_percent: "0")

    assert_no_difference [ "RetirementPlan.count", "RetirementPlan::Stream.count" ] do
      assert setup.valid?
      assert RetirementPlan::Outlook.new(setup.plan, as_of: @as_of).simulation.rows.any?
      # 100,000 less a quarter in tax.
      assert_equal 75_000, setup.projection.annual_income
    end
  end

  private
    # This month's budget, with what each category gets.
    def budget_for(total:, **amounts)
      budget = @user.family.budgets.create!(start_date: @as_of, end_date: @as_of.end_of_month, currency: "USD", budgeted_spending: total)
      amounts.each { |name, amount| budget.budget_categories.create!(category: categories(name), budgeted_spending: amount, currency: "USD") }
    end

    def spending_of(setup)
      setup.plan.streams.select { |line| line.kind == "expense" && line.source.in?(%w[manual seeded_home]) }
    end

    HOUSEHOLD = %i[tax_rate_percent state accounts children expenses].freeze

    # Answers of the user's own, and of the household.
    def build(**answers)
      household = { expenses: { unallocated: "3000" }, **answers.slice(*HOUSEHOLD) }
      RetirementPlan::Setup.new(user: @user, as_of: @as_of, **household, you: { birth_year: 1986, retirement_age: 60, end_age: 90, **answers.except(*HOUSEHOLD) })
    end

    def couple(you: {}, partner: {}, **household)
      RetirementPlan::Setup.new(
        user: @user, as_of: @as_of, with_partner: "1", tax_rate_percent: "25", expenses: { unallocated: "3000" }, **household,
        you: { birth_year: 1986, retirement_age: 60, end_age: 90, **you }, partner: { name: "Sam", birth_year: 1990, **partner }
      )
    end

    def salary_of(setup)
      setup.plan.streams.find(&:salary?)
    end
end
