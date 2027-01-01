require "test_helper"

class Planning::MilestonesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    RetirementPlan.where(user: [ @user, users(:family_member) ]).delete_all
    @year = Date.current.year
    @plan = RetirementPlan.create!(user: @user, birth_year: @year - 40, retirement_date: Date.new(@year + 20, 1, 1), streams_seeded_on: Date.current)
    @living = @plan.streams.create!(kind: "expense", name: "Living", annual_amount: 10_000)
    sign_in @user
    ensure_tailwind_build
  end

  test "lists milestones by when they come, with retirement and the end of the plan" do
    house = create_milestone("House", @year + 5)
    past = create_milestone("College", @year - 5)
    never = create_milestone("Never", @year + 150)
    off = create_milestone("Idle", @year + 6, active: false)

    get planning_milestones_url

    assert_response :success
    rows = css_select("[data-milestone-row]").map { |row| row["data-milestone-row"] }
    assert_equal [ past.id, house.id, "retirement", "end", never.id, off.id ], rows
    assert_select "#milestone-list", text: /#{I18n.t("planning.milestones.list.missed", names: "Never", count: 1)}/
  end

  test "a milestone nobody wants a warning for is listed without one" do
    create_milestone("Never", @year + 150, warn_if_never: false)

    get planning_milestones_url
    assert_select "#milestone-list", text: /#{I18n.t("planning.milestones.list.missed", names: "Never", count: 1)}/, count: 0
  end

  test "invites a plan first, and refuses milestones without one" do
    @plan.destroy!

    get planning_milestones_url
    assert_response :success
    assert_select "a[href='#{planning_setup_path}']"

    get new_planning_milestone_url
    assert_response :not_found
  end

  test "every type opens a form filled in for it" do
    RetirementPlan::Milestone::PRESETS.each_key do |preset|
      get new_planning_milestone_url(preset: preset)
      assert_response :success, preset
    end
    assert_select "input[name='milestone[criteria_attributes][0][amount]'][value='50']"
  end

  test "a milestone is added in a dialog over the page" do
    get planning_milestones_url
    assert_select "a[href='#{new_planning_milestone_path(preset: "home", plan_id: @plan.id)}'][data-turbo-frame=modal]"

    get new_planning_milestone_url(preset: "home"), headers: { "Turbo-Frame" => "modal" }
    assert_select "turbo-frame#modal dialog #plan-milestone-form[data-turbo-frame=modal]"

    post planning_milestones_url, params: { milestone: { name: "", preset: "home" } }, headers: { "Turbo-Frame" => "modal" }
    assert_response :unprocessable_entity
    assert_select "turbo-frame#modal dialog #plan-milestone-form"
  end

  test "saves conditions on money and dates together" do
    post planning_milestones_url, params: { milestone: { name: "Rich and old", preset: "custom", criteria_attributes: {
      "0" => { subject: "metric", operator: "reaches", measure: "net_worth", target: "today", amount: "1000000" },
      "7" => { subject: "age", operator: "in", age: "50", joiner: "or" }
    } } }

    assert_redirected_to planning_milestones_path(plan_id: @plan.id)
    milestone = @plan.custom_milestones.first
    assert_equal [ [ "metric", 0, "and" ], [ "age", 1, "or" ] ], milestone.criteria.map { |c| [ c.subject, c.position, c.joiner ] }

    follow_redirect!
    assert_select "[data-milestone-row='#{milestone.id}']", text: /When net worth reaches \$1,000,000 or from age 50/
  end

  test "a milestone can follow one account, and says which" do
    account = accounts(:depository)
    get new_planning_milestone_url
    assert_select "select[name='milestone[criteria_attributes][0][measure]'] option[value='#{account.id}']", text: /#{account.name}/

    post planning_milestones_url, params: { milestone: { name: "Cushion", preset: "custom", criteria_attributes: {
      "0" => { subject: "metric", operator: "reaches", measure: account.id, target: "today", amount: "50000" }
    } } }
    milestone = @plan.custom_milestones.first
    follow_redirect!
    assert_select "[data-milestone-row='#{milestone.id}']", text: /When #{account.name} reaches \$50,000/

    get edit_planning_milestone_url(milestone)
    assert_select "option[value='#{account.id}'][selected]"
  end

  test "a change is drawn with what is tied to it, and saved nowhere" do
    house = create_milestone("House", @year + 10)
    @living.update!(end_anchor: house.id)

    assert_no_difference [ "RetirementPlan::Milestone.count", "RetirementPlan::MilestoneCriterion.count" ] do
      patch preview_planning_milestone_url(house), params: { milestone: { criteria_attributes: {
        "0" => { id: house.criteria.first.id, _destroy: "1" }, "1" => { subject: "age", operator: "in", age: "45" }
      } } }
      assert_select "turbo-frame#plan-section-outlook", text: /January #{@year + 5}, at 45\s+Was January #{@year + 10}, at 50/

      post preview_planning_milestones_url, params: { milestone: { name: "", preset: "custom", criteria_attributes: { "0" => { subject: "age", operator: "in", age: "48" } } } }
      assert_select "turbo-frame#plan-section-outlook", text: /#{@year + 8}, at 48/

      patch preview_planning_milestone_url(house), params: { milestone: { active: "0" } }
      assert_select "template[data-step=settings]", text: "Switched off"
    end
    assert_equal @year + 10, house.criteria.reload.sole.year
  end

  test "one added from a line's own menu comes back for it to follow" do
    year = Date.current.year + 9
    criterion = { subject: "year", operator: "in", year: year, month: 9 }
    post planning_milestones_url, params: { milestone: { name: "College", criteria_attributes: [ criterion ] } }, as: :json

    assert_response :created
    milestone = RetirementPlan.find_by!(user: users(:family_admin), main: true).custom_milestones.find_by!(name: "College")
    assert_equal 9, milestone.criteria.sole.month
    assert_equal [ milestone.id, year, 9, year + 8 / 12.0 ], response.parsed_body["mark"].values_at("id", "year", "month", "from")

    post planning_milestones_url, params: { milestone: { name: "", criteria_attributes: [ criterion ] } }, as: :json
    assert_response :unprocessable_entity
    assert_match(/Name/, response.parsed_body["error"])
  end

  test "a move can change where the plan pays state and local tax" do
    get new_planning_milestone_url(preset: "move")
    assert_select "select[name='milestone[tax_state]']", count: 0

    @plan.update!(tax_by_bracket: true)
    get new_planning_milestone_url(preset: "home")
    assert_select "select[name='milestone[tax_state]']", count: 0
    get new_planning_milestone_url(preset: "move")
    assert_select "select[name='milestone[tax_state]']"

    post planning_milestones_url, params: { milestone: { name: "Move", preset: "move", tax_state: "OH", tax_place: "OH/elsewhere", tax_local_rate_percent: "1.5",
                                                         criteria_attributes: { "0" => { subject: "year", operator: "in", year: @year + 5 } } } }
    move = @plan.custom_milestones.first
    assert_equal [ "OH", "OH/elsewhere", BigDecimal("0.015") ], move.values_at(:tax_state, :tax_place, :tax_local_rate)

    follow_redirect!
    assert_select "[data-milestone-row='#{move.id}'] [data-milestone-taxes]", text: /Ohio/
    patch preview_planning_milestone_url(move), params: { milestone: { tax_state: "TX" } }
    assert_select "template[data-step=taxes]", text: "Texas"
    assert_equal "OH", move.reload.tax_state
  end

  test "a refused form says why" do
    post planning_milestones_url, params: { milestone: { name: "", preset: "custom", criteria_attributes: { "0" => { subject: "year", operator: "in", year: "" } } } }

    assert_response :unprocessable_entity
    assert_equal 0, @plan.custom_milestones.count
  end

  test "conditions can be changed and removed, but not all of them" do
    house = create_milestone("House", @year + 5)
    first = house.criteria.first

    patch planning_milestone_url(house), params: { milestone: { criteria_attributes: { "0" => { id: first.id, _destroy: "1" } } } }
    assert_response :unprocessable_entity
    assert_equal 1, house.criteria.reload.count

    patch planning_milestone_url(house), params: { milestone: { criteria_attributes: {
      "0" => { id: first.id, _destroy: "1" }, "1" => { subject: "milestone", operator: "at", other_anchor: "retirement", offset_years: "-2" }
    } } }
    assert_redirected_to planning_milestones_path(plan_id: @plan.id)
    assert_equal [ true, -2 ], house.criteria.reload.sole.values_at(:at_retirement, :offset_years)
  end

  test "a milestone something is set years ahead of keeps a date" do
    house = create_milestone("House", @year + 5)
    @living.update!(end_anchor: house.id, end_offset_years: -1)

    patch planning_milestone_url(house), params: { milestone: { criteria_attributes: { "0" => {
      id: house.criteria.first.id, subject: "metric", operator: "reaches", measure: "savings", target: "today", amount: "1000000"
    } } } }

    assert_response :unprocessable_entity
    assert_select "#plan-milestone-form", text: /Living/
  end

  test "switches off, duplicates, and asks before deleting" do
    house = create_milestone("House", @year + 5)
    @living.update!(end_anchor: house.id)

    patch planning_milestone_url(house, milestone: { active: false })
    assert_not house.reload.active?
    patch planning_milestone_url(house, milestone: { active: true })

    assert_difference("@plan.custom_milestones.count", 1) { post duplicate_planning_milestone_url(house) }

    get delete_planning_milestone_url(house)
    assert_select "[data-tied] li", text: /Living/

    delete planning_milestone_url(house)
    assert_redirected_to planning_milestones_path(plan_id: @plan.id)
    assert_equal [ nil, @year + 4 ], @living.reload.values_at(:end_milestone_id, :end_year)
  end

  test "deleting one never reached is refused while something waits for it" do
    never = create_milestone("Never", @year + 150)
    @plan.streams.create!(kind: "expense", name: "Trip", annual_amount: 1, start_anchor: never.id)

    delete planning_milestone_url(never)
    assert_response :unprocessable_entity
    assert_select "dialog", text: /Trip/
    assert RetirementPlan::Milestone.exists?(never.id)
  end

  test "another user's milestones are not found" do
    theirs = RetirementPlan.create!(user: users(:family_member), birth_year: 1980).custom_milestones.new(name: "Theirs")
    theirs.criteria.build(subject: "year", operator: "in", year: 2040)
    theirs.save!

    get edit_planning_milestone_url(theirs)
    assert_response :not_found
    delete planning_milestone_url(theirs)
    assert_response :not_found
  end

  test "the planner ties lines to milestones, marks them on the chart, and warns of ones that never start" do
    house = create_milestone("House", @year + 5)
    hidden = create_milestone("Hidden", @year + 6, show_on_chart: false)
    never = create_milestone("Never", @year + 150)

    post retirement_plan_streams_url, params: { retirement_plan_stream: {
      kind: "expense", name: "Upkeep", amount: "5000", start_anchor: house.id, start_edge: "after", start_offset_years: "1", end_anchor: "retirement", end_edge: "until"
    } }
    @plan.streams.create!(kind: "expense", name: "Trip", annual_amount: 1, start_anchor: never.id)
    upkeep = @plan.streams.find_by!(name: "Upkeep")
    assert_equal [ [ house.id, "after", 1 ], [ "retirement", "until", 0 ] ], [ upkeep.start_link, upkeep.end_link ]

    get retirement_plan_url
    assert_response :success
    assert_select "[data-stream-id='#{upkeep.id}']", text: /Each year, 2 years after House to Retirement/
    assert_select "[data-never-starts]", count: 1
    assert_select "[data-chart-marker='#{house.id}']"
    assert_select "[data-chart-marker='#{hidden.id}']", count: 0
    assert_select "#retirement-planner-milestones [data-marker='#{hidden.id}']", text: /Hidden/

    [ planning_root_url, chart_retirement_plan_url ].each do |page|
      get page
      assert_select "[data-chart-marker='#{house.id}']"
    end
  end

  private
    def create_milestone(name, year, **options)
      milestone = @plan.custom_milestones.new(name: name, **options)
      milestone.criteria.build(subject: "year", operator: "in", year: year)
      milestone.save!
      milestone
    end
end
