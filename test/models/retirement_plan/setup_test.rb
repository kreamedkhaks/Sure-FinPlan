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
    assert setup.errors.include?(:birth_year)

    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, birth_year: "1986")
    assert setup.save, setup.errors.full_messages.to_sentence
    assert_equal RetirementPlan::Setup::TYPICAL[:salary], salary_of(setup).annual_amount
    assert_equal Date.new(2051, 1, 1), setup.plan.retirement_date
  end

  test "typical figures are only for a family that uses the dollar" do
    @user.family.update!(currency: "EUR")
    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, birth_year: 1986)

    assert_nil setup.estimate(:salary)
    assert_nil setup.estimate(:social_security)
    assert_nil salary_of(setup)
    assert setup.valid?
  end

  test "an explicit zero is not replaced with an estimate" do
    setup = build(salary: "0", monthly_spending: "0", match_percent: "0")

    assert_nil salary_of(setup)
    assert_empty setup.plan.streams.select { |line| line.kind == "expense" && line.source == "manual" }
  end

  test "brings answers out of range into it" do
    setup = build(tax_rate_percent: "80", contribution_percent: "140", retirement_age: 20, end_age: 200, social_security_age: 50)

    assert setup.valid?, setup.errors.full_messages.to_sentence
    assert_equal [ 50, 100 ], [ setup.figure(:tax_rate_percent), setup.figure(:contribution_percent) ]
    assert_equal [ 40, 120, 62 ], %i[retirement_age end_age social_security_age].map { |age| setup.age_figure(age) }
  end

  test "an employer that puts in more than the user is a match of over 100%" do
    pay = salary_of(build(contribution_percent: "4", match_percent: "6"))

    assert_in_delta 0.06, pay.employer_rate, 0.0001
    assert_equal 0, salary_of(build(contribution_percent: "0", match_percent: "6")).employer_rate
  end

  test "someone retired has stopped already and is asked for their benefit" do
    setup = RetirementPlan::Setup.new(user: @user, as_of: @as_of, birth_year: 1956, work_status: "retired", salary: "90000", social_security: "1500", pension: "400", tax_rate_percent: "12")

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
    assert_equal %w[have income spending retirement], setup.steps
    assert_equal [ 100_000, 10, 5, 25, 60 ], [ setup.salary, setup.contribution_percent, setup.match_percent, setup.tax_rate_percent, setup.retirement_age ]

    assert setup.save, setup.errors.full_messages.to_sentence
    plan = @user.retirement_plans.find_by!(name: "Plan 2")
    assert_not plan.main?
    assert_equal 0.031.to_d, plan.inflation_rate
    assert_equal [ accounts(:depository).id ], plan.funding_links.map(&:account_id)

    third = RetirementPlan::Setup.start(user: @user, as_of: @as_of)
    assert third.save
    assert_equal "Plan 3", third.plan.name
  end

  test "asks about work and tax when the main plan does not say" do
    RetirementPlan.create!(user: @user, birth_year: 1986, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: @as_of)

    assert_equal %w[work taxes have income spending retirement], RetirementPlan::Setup.start(user: @user, as_of: @as_of).steps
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
    texas, california = %w[TX CA].map { |state| build(salary: "90000", state: state) }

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
    def build(**attributes)
      RetirementPlan::Setup.new(user: @user, as_of: @as_of, birth_year: 1986, retirement_age: 60, end_age: 90, monthly_spending: "3000", **attributes)
    end

    def salary_of(setup)
      setup.plan.streams.find(&:salary?)
    end
end
