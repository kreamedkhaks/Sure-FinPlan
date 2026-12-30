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
    setup = build(salary: "0", monthly_spending: "0", match_percent: "0")

    assert_nil salary_of(setup)
    assert_empty setup.plan.streams.select { |line| line.kind == "expense" && line.source == "manual" }
  end

  test "spending split by category is a line for each, with blanks a share of the total" do
    setup = build(split_spending: "1", monthly_spending: "3000", category_food: "900", category_fun: "0")

    assert_equal [ 900, 780, 0 ], %i[category_food category_home category_fun].map { |name| setup.figure(name) }
    assert_equal 900 + 780 + 660 + 180 + 360, setup.spending_total

    assert_equal 4_055, build(split_spending: "1", monthly_spending: "4055").spending_total

    lines = spending_of(setup)
    assert_equal 5, lines.size
    assert_equal 900 * 12, lines.find { |line| line.name == RetirementPlan::Setup.line_name(:category_food) }.annual_amount
    assert_equal 100, RetirementPlan::Setup::CATEGORIES.values.sum
  end

  test "rent is its own line, and comes out of estimated spending" do
    owned = build(monthly_spending: nil, rent: "1000")
    assert owned.owns_home?
    assert_equal 1, spending_of(owned).size

    accounts(:property).update!(subtype: "investment_property")
    without = build(monthly_spending: nil).figure(:monthly_spending)
    setup = build(monthly_spending: nil, rent: "1000")

    assert_not setup.owns_home?
    assert_equal [ without - 1000, 0 ].max, setup.figure(:monthly_spending)
    assert_equal 12_000, spending_of(setup).find { |line| line.name == RetirementPlan::Setup.line_name(:rent) }.annual_amount
    assert_equal 3000, build(rent: "1000").figure(:monthly_spending)
  end

  test "says what blank spending is based on" do
    IncomeStatement.any_instance.stubs(:median_expense).returns(2_000)
    assert_equal :current, build.spending_basis

    IncomeStatement.any_instance.stubs(:median_expense).returns(0)
    assert_equal :average, build.spending_basis

    assert build.save
    assert_equal :main_plan, RetirementPlan::Setup.start(user: @user, as_of: @as_of).spending_basis

    @user.family.update!(currency: "EUR")
    assert_nil build(monthly_spending: nil).spending_basis
  end

  test "a later plan starts from the spending of the main one" do
    accounts(:property).update!(subtype: "investment_property")
    assert build(rent: "1200").save
    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal [ 1200, 3000, false ], [ later.rent, later.monthly_spending, later.split_spending ]

    RetirementPlan.where(user: @user).delete_all
    assert build(split_spending: "1", category_food: "900", category_fun: "0").save
    later = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert_equal [ 900, 0, true ], [ later.category_food, later.category_fun, later.split_spending ]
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

  test "someone on a break is paid from when they go back until they retire" do
    setup = build(work_status: "break", back_to_work_age: 43, bonus: "2000")
    pay = salary_of(setup)

    assert_equal 1986 + 43, pay.start_year
    assert pay.end_at_retirement?
    assert_equal 2, setup.plan.streams.count { |line| line.start_year == 1986 + 43 }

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
    main.update!(inflation_rate: 0.031)
    main.funding_links.create!(account: accounts(:depository))

    setup = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    you = setup.you
    assert setup.filled_in?
    assert_equal [ 100_000, 10, 5, 25, 60, 90 ], [ you.salary, you.contribution_percent, you.match_percent, setup.tax_rate_percent, you.retirement_age, you.end_age ]

    assert setup.save, setup.errors.full_messages.to_sentence
    plan = @user.retirement_plans.find_by!(name: "Plan 2")
    assert_not plan.main?
    assert_equal 0.031.to_d, plan.inflation_rate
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
    def spending_of(setup)
      setup.plan.streams.select { |line| line.kind == "expense" && line.source == "manual" }
    end

    HOUSEHOLD = [ :tax_rate_percent, :monthly_spending, :state, :accounts, :children, :rent, :split_spending, *RetirementPlan::Setup::CATEGORIES.keys ].freeze

    # Answers of the user's own, and of the household.
    def build(**answers)
      household = { monthly_spending: "3000", **answers.slice(*HOUSEHOLD) }
      RetirementPlan::Setup.new(user: @user, as_of: @as_of, **household, you: { birth_year: 1986, retirement_age: 60, end_age: 90, **answers.except(*HOUSEHOLD) })
    end

    def couple(you: {}, partner: {}, **household)
      RetirementPlan::Setup.new(
        user: @user, as_of: @as_of, with_partner: "1", tax_rate_percent: "25", monthly_spending: "3000", **household,
        you: { birth_year: 1986, retirement_age: 60, end_age: 90, **you }, partner: { name: "Sam", birth_year: 1990, **partner }
      )
    end

    def salary_of(setup)
      setup.plan.streams.find(&:salary?)
    end
end
