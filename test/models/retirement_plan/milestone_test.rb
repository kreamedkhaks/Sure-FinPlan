require "test_helper"

# A plan's saved milestones, what is tied to them, and what becomes of that
# when a plan is copied or a milestone deleted.
class RetirementPlan::MilestoneTest < ActiveSupport::TestCase
  AS_OF = Date.new(2026, 1, 1)

  setup do
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    @plan = RetirementPlan.create!(user: @user, birth_year: 1980, retirement_date: Date.new(2050, 1, 1), streams_seeded_on: AS_OF)
    @living = @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
  end

  test "every type starts as a milestone that can be saved" do
    RetirementPlan::Milestone::PRESETS.each_key do |preset|
      milestone = RetirementPlan::Milestone.from_preset(@plan, preset, year: 2030)
      milestone.name ||= "Mine"
      assert milestone.save, "#{preset}: #{milestone.errors.full_messages}"
    end
  end

  test "needs a name and a condition" do
    milestone = @plan.custom_milestones.new(name: " ")

    assert_not milestone.valid?
    assert milestone.errors.of_kind?(:name, :blank)
    assert milestone.errors.of_kind?(:base, :no_criteria)
  end

  test "an age is a year for the simulation, and changing a condition's subject clears the rest" do
    milestone = create_milestone("Sixty", subject: "age", operator: "in", age: 60)
    assert_equal 2040, moments[milestone.id].year

    milestone.criteria.first.update!(subject: "year", year: 2035)
    assert_nil milestone.criteria.first.age
    assert_equal 2035, moments[milestone.id].year
  end

  test "a condition follows only another milestone of the same plan" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    elsewhere = @plan.copy!(name: "Other").custom_milestones.first

    assert_not criterion_for(house, other_anchor: house.id).valid?
    assert_not criterion_for(house, other_anchor: elsewhere.id).valid?
    assert_not criterion_for(house, other_anchor: "").valid?
    assert criterion_for(house, other_anchor: "retirement").valid?
  end

  test "years ahead of a milestone that waits on money are refused" do
    rich = create_milestone("Rich", **reaches(10**7))
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)

    assert_not criterion_for(house, other_anchor: rich.id, offset_years: -1).valid?
    assert criterion_for(house, other_anchor: rich.id, offset_years: 1).valid?
    assert_not @plan.streams.new(kind: "expense", name: "Car", amount: 1, start_anchor: rich.id, start_offset_years: -1).valid?
    assert @plan.streams.new(kind: "expense", name: "Car", amount: 1, start_anchor: house.id, start_offset_years: -1).valid?
  end

  test "a stream tied to a milestone drops its own year, and a link to another plan's is refused" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    @living.update!(start_year: 2028, start_anchor: house.id)

    assert_nil @living.start_year
    assert_equal [ house.id, "from", 0 ], @living.start_link

    elsewhere = @plan.copy!(name: "Other").custom_milestones.first
    assert_not @living.update(end_anchor: elsewhere.id)
  end

  test "an inactive milestone never comes, and its links stay" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    @plan.streams.create!(kind: "expense", name: "Upkeep", annual_amount: 5_000, start_anchor: house.id)
    before = simulation.rows.last.end_value

    house.update!(active: false)
    assert_nil moments[house.id]
    assert_operator simulation.rows.last.end_value, :>=, before
    assert_equal 1, house.starting_streams.count
  end

  test "the types that look at net worth and debt read the user's own accounts" do
    net_worth = create_milestone("Now", subject: "metric", metric: "net_worth", operator: "exceeds", target: "today", amount: 0)
    debt = create_milestone("Owing", subject: "metric", metric: "debt", operator: "exceeds", target: "today", amount: 0)
    sheet = @user.family.balance_sheet(user: @user)

    assert_equal sheet.net_worth.positive?, moments[net_worth.id]&.reached_already || false
    assert_equal sheet.liabilities.total.positive?, moments[debt.id]&.reached_already || false
  end

  test "a copied plan's streams and conditions are tied to its own milestones" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    create_milestone("Sell", subject: "milestone", operator: "at", other_anchor: house.id, offset_years: 5)
    @living.update!(end_anchor: house.id)

    copy = @plan.copy!(name: "Other")
    theirs = copy.custom_milestones.index_by(&:name)

    assert_equal %w[House Sell], theirs.keys.sort
    assert_not_equal house.id, theirs["House"].id
    assert_equal theirs["House"].id, theirs["Sell"].criteria.first.other_milestone_id
    assert_equal theirs["House"].id, copy.streams.first.end_milestone_id
  end

  test "keeping a What If brings its milestones with it" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    create_milestone("Sell", subject: "milestone", operator: "at", other_anchor: house.id, offset_years: 5)
    @living.update!(end_anchor: house.id)
    draft = @plan.start_what_if!
    draft.custom_milestones.find_by!(name: "House").criteria.first.update!(year: 2033)

    draft.keep_what_if!

    @plan.reload
    kept = @plan.custom_milestones.find_by!(name: "House")
    assert_equal 2, @plan.custom_milestones.count
    assert_equal 2033, kept.criteria.first.year
    assert_equal kept.id, @plan.streams.first.end_milestone_id
  end

  test "part-time years follow milestones, and keep their dates when one is deleted" do
    baby = create_milestone("Baby", subject: "year", operator: "in", year: 2030, month: 4)
    school = create_milestone("School", subject: "year", operator: "in", year: 2035, month: 9)
    @plan.update!(own_income: true)
    pay = @plan.streams.create!(kind: "income", income_type: "salary", name: "Pay", annual_amount: 120_000, end_anchor: "retirement",
                                part_time_share: "0.5", part_time_from_anchor: baby.id, part_time_to_anchor: school.id)
    share = lambda do |year|
      moments = @plan.reload.milestone_moments(as_of: AS_OF)
      RetirementPlan::Timeline.settle([ pay.reload.to_simulation_stream(currency: "USD", date: AS_OF) ], moments).first.part_time.share_in(year).round(3).to_f
    end

    assert_equal [ 1, 0.625, 0.5, 0.667, 1 ], [ 2029, 2030, 2031, 2035, 2036 ].map(&share)

    copy = @plan.copy!(name: "Other")
    assert_equal copy.custom_milestones.find_by!(name: "School").id, copy.streams.find_by!(name: "Pay").part_time_to_milestone_id

    [ baby, school ].each { |milestone| assert milestone.remove(@plan.reload.milestone_moments(as_of: AS_OF)) }
    assert_equal [ nil, nil, 2030, 4, 2035, 8 ],
                 pay.reload.values_at(:part_time_from_milestone_id, :part_time_to_milestone_id, :part_time_from, :part_time_from_month, :part_time_to, :part_time_to_month)
    assert_equal [ 0.625, 0.667 ], [ 2030, 2035 ].map(&share)
  end

  test "part-time years that wait on a milestone never reached never come, and hold on to it" do
    never = create_milestone("Never", subject: "metric", metric: "net_worth", operator: "reaches", target: "future", amount: 900_000_000_000)
    pay = @plan.streams.create!(kind: "income", income_type: "salary", name: "Pay", annual_amount: 120_000, part_time_share: "0.5", part_time_from_anchor: never.id, part_time_to_anchor: "retirement")

    settled = RetirementPlan::Timeline.settle([ pay.to_simulation_stream(currency: "USD", date: AS_OF) ], @plan.milestone_moments(as_of: AS_OF))
    assert_nil settled.first.part_time
    assert_not never.remove(@plan.milestone_moments(as_of: AS_OF))
    assert_includes never.errors.full_messages.to_sentence, "Pay"
  end

  test "a plan goes with its milestones, whatever is tied to them" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    create_milestone("Sell", subject: "milestone", operator: "at", other_anchor: house.id)
    @living.update!(start_anchor: house.id)

    @plan.reload.destroy!
    assert_not RetirementPlan::Milestone.exists?(house.id)
  end

  test "deleting a milestone leaves what was tied to it in the years it had" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    sell = create_milestone("Sell", subject: "milestone", operator: "at", other_anchor: house.id, offset_years: 5)
    later = @plan.streams.create!(kind: "expense", name: "Upkeep", annual_amount: 5_000, start_anchor: house.id, start_edge: "after")
    @living.update!(end_anchor: house.id)
    before = simulation.rows.map(&:end_value)

    assert house.remove(moments)

    @plan = RetirementPlan.find(@plan.id)
    assert_equal [ 2031, 2029 ], [ later.reload.start_year, @living.reload.end_year ]
    assert_equal [ "year", 2035 ], sell.criteria.reload.first.values_at(:subject, :year)
    assert_equal before, simulation.rows.map(&:end_value)
  end

  test "what was tied to a deleted milestone keeps its month" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030, month: 5)
    sell = create_milestone("Sell", subject: "milestone", operator: "at", other_anchor: house.id, offset_years: 5)
    upkeep = @plan.streams.create!(kind: "expense", name: "Upkeep", annual_amount: 5_000, start_anchor: house.id)
    @living.update!(end_anchor: house.id)
    before = simulation.rows.map(&:end_value)

    assert house.remove(moments)

    @plan = RetirementPlan.find(@plan.id)
    assert_equal [ 2030, 5, 2030, 4 ], [ *upkeep.reload.values_at(:start_year, :start_month), *@living.reload.values_at(:end_year, :end_month) ]
    assert_equal [ 2035, 5 ], sell.criteria.reload.first.values_at(:year, :month)
    assert_equal before, simulation.rows.map(&:end_value)
  end

  test "an age comes in the month of birth, and only a year has a month of its own" do
    @plan.update!(birth_month: 9)
    fifty = create_milestone("Fifty", subject: "age", operator: "in", age: 50, month: 3)

    assert_nil fifty.criteria.first.month
    assert_equal [ @plan.birth_year + 50, 9 ], moments[fifty.id].then { [ _1.year, _1.month ] }
    assert_raises(ActiveRecord::RecordInvalid) { create_milestone("Odd", subject: "year", operator: "in", year: 2030, month: 13) }
  end

  test "one never reached is kept while something waits to start with it" do
    never = create_milestone("Never", subject: "year", operator: "in", year: 2150)
    trip = @plan.streams.create!(kind: "expense", name: "Trip", annual_amount: 5_000, start_anchor: never.id)

    assert_not never.remove(moments)
    assert_match "Trip", never.errors.full_messages.to_sentence
    assert_equal never.id, trip.reload.start_milestone_id

    trip.destroy!
    @living.update!(end_anchor: never.id)
    assert never.remove(moments)
    assert_equal [ nil, nil ], [ @living.reload.end_year, @living.end_milestone_id ]
  end

  test "a duplicate has the conditions, and nothing tied to it" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    @living.update!(end_anchor: house.id)

    copy = house.duplicate!
    assert_equal [ "House", 2030 ], [ copy.name, copy.criteria.first.year ]
    assert_empty copy.ending_streams
  end

  test "a milestone follows an account that can fund the plan" do
    account = accounts(:depository)
    account.balances.create!(date: AS_OF, balance: 5_000, currency: "USD")
    milestone = create_milestone("Cash", subject: "metric", measure: account.id, operator: "reaches", target: "today", amount: 0)
    assert_equal [ "account", account ], milestone.criteria.first.then { |criterion| [ criterion.metric, criterion.account ] }
    assert moments[milestone.id].reached_already

    [ accounts(:property).id, SecureRandom.uuid, "nonsense" ].each do |other|
      criterion = milestone.criteria.first.tap { |one| one.measure = other }
      assert_not criterion.valid?, other
      assert criterion.errors.include?(:measure), other
    end

    milestone.criteria.first.update!(measure: "savings")
    assert_nil milestone.criteria.first.account_id
  end

  test "a milestone whose account is deleted is not reached" do
    account = @user.family.accounts.create!(name: "Old savings", balance: 500, currency: "USD", accountable: Depository.new, owner: @user)
    milestone = create_milestone("Old", subject: "metric", measure: account.id, operator: "reaches", target: "today", amount: 0)
    Account.where(id: account.id).delete_all

    assert_nil milestone.criteria.reload.first.account_id
    assert_nil moments[milestone.id]
  end

  test "a change to a milestone runs the simulated markets again" do
    house = create_milestone("House", subject: "year", operator: "in", year: 2030)
    key = ->() { RetirementPlan::MonteCarloCache.key(RetirementPlan.find(@plan.id), as_of: AS_OF) }
    before = key.call

    house.criteria.first.update!(year: 2031)
    assert_not_equal before, key.call
  end

  private
    def create_milestone(name, **criterion)
      milestone = @plan.custom_milestones.new(name: name)
      milestone.criteria.build(criterion)
      milestone.save!
      milestone
    end

    def reaches(amount)
      { subject: "metric", metric: "savings", operator: "reaches", target: "today", amount: amount }
    end

    def criterion_for(milestone, **options)
      milestone.criteria.new(subject: "milestone", operator: "at", **options)
    end

    # A fresh plan each time: a plan remembers what it read.
    def moments
      RetirementPlan.find(@plan.id).milestone_moments(as_of: AS_OF)
    end

    def simulation
      RetirementPlan::Outlook.new(RetirementPlan.find(@plan.id), as_of: AS_OF).simulation
    end
end
