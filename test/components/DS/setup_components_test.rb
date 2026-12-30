require "test_helper"

class DS::SetupComponentsTest < ViewComponent::TestCase
  test "a slider submits a plain number and rests on its estimate without one" do
    render_inline DS::SliderField.new(name: "plan[pay]", label: "Pay", hint: "A year", max: 200, estimate: 50, unit: :money, currency: "USD")

    assert_selector "input[type=hidden][name='plan[pay]']", visible: :all
    assert_no_selector "input[type=hidden][value]", visible: :all
    assert_selector "input[type=range][value='50'][max='200'][style='--slider-fill: 25.0%']"
    assert_selector "label[for=plan_pay]", text: "Pay"
    assert_selector "input#plan_pay[aria-describedby=plan_pay_hint]"
  end

  test "a slider stretches to a number past its scale" do
    render_inline DS::SliderField.new(name: "pay", label: "Pay", max: 200, value: 1234.5, limit: 5_000)

    assert_selector "input[type=hidden][value='1234.5']", visible: :all
    assert_selector "input[type=range][max='1400']"
    assert_selector "[data-value='1400']", visible: :all
  end

  test "a slider refuses a unit it cannot show" do
    assert_raises(ArgumentError) { DS::SliderField.new(name: "pay", label: "Pay", max: 1, unit: :miles) }
  end

  test "a choice card says whether it is the current answer" do
    render_inline DS::ChoiceCard.new(title: "Working", description: "A job", icon: "briefcase", active: true, data: { status: "working" })
    assert_selector "button[type=button][aria-pressed=true][data-status=working]", text: "Working"

    render_inline DS::ChoiceCard.new(title: "Open", description: "Now", icon: "sun")
    assert_no_selector "button[aria-pressed]"
  end

  test "dots go back but not ahead" do
    render_inline DS::StepDots.new(steps: %w[One Two Three], label: "Steps", current: 1)

    assert_selector "nav[aria-label=Steps] button[aria-current=step][aria-label=Two]"
    assert_selector "button[aria-label=One]:not([disabled])"
    assert_selector "button[aria-label=Three][disabled]"
  end
end
