require "test_helper"

# A tax strategy whose start and end follow milestones: the years that gives it,
# and what becomes of it as the milestone moves, passes, is never reached, goes,
# or is copied into a What If.
class RetirementPlan::StrategyWindowsTest < ActiveSupport::TestCase
  setup do
    travel_to Date.new(2027, 3, 15)
    @user = users(:family_admin)
    RetirementPlan.where(user: @user).delete_all
    accounts(:investment).accountable.update!(subtype: "ira")
    { accounts(:depository) => 300_000, accounts(:investment) => 900_000 }.each do |account, amount|
      account.balances.delete_all
      account.balances.create!(date: Date.current, currency: account.currency, balance: amount, start_cash_balance: amount, start_non_cash_balance: 0,
                               cash_inflows: 0, cash_outflows: 0, flows_factor: 1)
    end
    @plan = RetirementPlan.create!(user: @user, birth_year: 1965, end_age: 80, retirement_date: Date.new(2030, 1, 1), streams_seeded_on: Date.current, tax_by_bracket: true,
                                   strategy_bracket: 12, strategy_converts: true)
    @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 20_000)
    @move = create_milestone("Move", year: 2031, month: 5)
    @leave = create_milestone("Leave", year: 2035, month: 1)
  end

  test "conversions start in the first whole year from a milestone and run through the year before one" do
    follow(conversions_from: @move.id, conversions_until: @leave.id)
    assert_equal (2032..2034).to_a, years

    move(@move, year: 2033, month: 1)
    move(@leave, year: 2036, month: 6)
    assert_equal (2033..2036).to_a, years
  end

  test "it comes to the same as the ages its milestones give" do
    follow(conversions_from: @move.id, conversions_until: @leave.id)
    linked = simulation.rows.map(&:end_value)
    follow(conversions_from: nil, conversions_until: nil)
    @plan.update!(conversions_from_age: 67, conversions_until_age: 69)
    assert_equal linked, simulation.rows.map(&:end_value)
  end

  test "one window that stops with a milestone hands over to one that starts with it" do
    follow(conversions_until: @move.id, harvests_from: @move.id)
    strategy = simulation.accounts.strategy
    assert_equal strategy.converting.end + 1, strategy.harvesting.begin
  end

  test "the whole strategy follows retirement, without any milestones" do
    @plan.custom_milestones.destroy_all
    follow(strategy_from: "retirement")
    assert_equal 2030, years.first
    @plan.update!(retirement_date: Date.new(2032, 7, 1))
    assert_equal 2033, years.first
  end

  test "a milestone behind already changes nothing for what starts, and stops the rest at once" do
    always = years
    move(@move, year: 2020, month: 1)
    follow(conversions_from: @move.id)
    assert_equal always, years
    follow(conversions_from: nil, conversions_until: @move.id)
    assert_empty years
  end

  test "what waits for a milestone that is never reached never starts, or never stops" do
    never = create_milestone("Rich", subject: "metric", metric: "savings", operator: "reaches", target: "today", amount: 1_000_000_000)
    follow(conversions_from: never.id)
    assert_empty years
    assert_not never.remove(@plan.milestone_moments(as_of: Date.current))
    assert_match "Roth conversions", never.errors.full_messages.sole

    follow(conversions_from: nil, conversions_until: never.id)
    assert_equal 2045, years.last
    assert never.reload.remove(@plan.milestone_moments(as_of: Date.current))
    assert_equal [ nil, nil ], [ @plan.reload.conversions_until_anchor, @plan.conversions_until_age ]
  end

  test "a milestone that waits on money settles with the strategy that follows it" do
    @plan.streams.sole.update!(annual_amount: 70_000)
    poor = create_milestone("Spent", subject: "metric", metric: "savings", operator: "falls_below", target: "today", amount: 1_100_000)
    follow(conversions_from: poor.id)
    first = RetirementPlan::StrategyWindows.first_year(simulation.moments.fetch(poor.id))
    assert_operator first, :>, 2027
    assert_equal first, years.first
  end

  test "deleting a milestone leaves the ages it gave" do
    follow(conversions_from: @move.id, conversions_until: @leave.id)
    before = years
    assert_equal [ [ "Roth conversions" ], [] ], @move.tied_names.values_at(:starting, :ending)
    [ @move, @leave ].each { |milestone| assert milestone.reload.remove(@plan.reload.milestone_moments(as_of: Date.current)) }

    @plan.reload
    assert_equal [ 67, 69, {} ], [ @plan.conversions_from_age, @plan.conversions_until_age, @plan.strategy_anchors ]
    assert_equal before, years
  end

  test "an age gives way to a milestone, and a year stands for an age" do
    @plan.update!(conversions_from_age: 70, conversions_from_anchor: @move.id)
    assert_nil @plan.conversions_from_age
    @plan.update!(conversions_from_anchor: "", conversions_from_year: "2040")
    assert_equal [ 75, 2040, {} ], [ @plan.conversions_from_age, @plan.conversions_from_year, @plan.strategy_anchors ]
  end

  test "it follows only the plan's own milestones, and not one at both ends" do
    other = RetirementPlan.create!(user: @user, main: false, name: "Other", birth_year: 1965)
    theirs = create_milestone("Theirs", plan: other, year: 2040)
    assert_not @plan.update(conversions_from_anchor: theirs.id)
    assert @plan.errors.added?(:conversions_from_age, :not_in_plan)
    assert_not @plan.reload.update(conversions_from_anchor: @move.id, conversions_until_anchor: @move.id)
    assert @plan.errors.added?(:conversions_until_age, :same_milestone)
  end

  test "a What If follows its own copies, and keeping it leaves the plan following those" do
    follow(conversions_from: @move.id, conversions_until: "retirement")
    draft = @plan.start_what_if!
    copy = draft.custom_milestones.find_by!(name: "Move")
    assert_equal({ "conversions_from" => copy.id, "conversions_until" => "retirement" }, draft.strategy_anchors)
    assert_not comparison(draft).trial?

    move(copy, year: 2034, month: 1)
    draft.reload.update!(conversions_until_anchor: nil)
    assert_predicate comparison(draft), :trial?
    plan = draft.keep_what_if!.reload
    assert_equal @plan, plan
    assert_equal({ "conversions_from" => copy.id }, plan.strategy_anchors)
    assert_equal 2034, years(plan).first
  end

  test "a What If's saved strategy follows its copies, and has the age of one it no longer has" do
    follow(conversions_from: @move.id, conversions_until: @leave.id)
    draft = @plan.start_what_if!
    draft.update!(strategy_bracket: 22, strategy_anchors: {})
    draft.custom_milestones.find_by!(name: "Leave").destroy!
    saved = draft.reload.with_saved_strategy(as_of: Date.current)

    assert_equal [ 12, 69 ], [ saved.strategy_bracket, saved.conversions_until_age ]
    assert_equal({ "conversions_from" => draft.custom_milestones.find_by!(name: "Move").id }, saved.strategy_anchors)
  end

  test "settings made on the plan bring a milestone its What If doesn't have, and what that waits for" do
    draft = @plan.start_what_if!
    first = create_milestone("First", year: 2036)
    second = create_milestone("Second", subject: "milestone", operator: "after", other_milestone_id: first.id, offset_years: 1)
    settings = draft.strategy_from_baseline("conversions_from_anchor" => second.id, "conversions_until_anchor" => "", "strategy_bracket" => "22")
    draft.update!(settings)

    assert_equal %w[First Leave Move Second], draft.custom_milestones.pluck(:name).sort
    copy = draft.custom_milestones.find(draft.conversions_from_anchor)
    assert_equal [ "Second", "First" ], [ copy.name, copy.criteria.sole.other_milestone.name ]
    assert_equal draft, copy.criteria.sole.other_milestone.retirement_plan
  end

  test "a milestone that moves gives the simulated markets another key" do
    follow(conversions_from: @move.id)
    assert_changes -> { RetirementPlan::MonteCarloCache.key(RetirementPlan.find(@plan.id), as_of: Date.current) } do
      move(@move, year: 2038, month: 1)
    end
  end

  private
    def follow(**ends)
      @plan.reload.update!(ends.transform_keys { |name| :"#{name}_anchor" })
    end

    def simulation(plan = @plan)
      RetirementPlan::Outlook.new(RetirementPlan.find(plan.id), as_of: Date.current).simulation
    end

    def years(plan = @plan)
      simulated = simulation(plan)
      simulated.rows.zip(simulated.records).filter_map { |row, record| row.year if record.converted.values.sum.positive? }
    end

    def comparison(draft)
      RetirementPlan::Comparison.new(RetirementPlan.find(@plan.id), RetirementPlan.find(draft.id), balance_sheet: @user.family.balance_sheet, as_of: Date.current)
    end

    def create_milestone(name, plan: @plan, **criterion)
      plan.custom_milestones.create!(name: name, criteria_attributes: [ { subject: "year", operator: "in", **criterion } ])
    end

    def move(milestone, **date)
      milestone.criteria.sole.update!(date)
    end
end
