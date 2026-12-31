require "test_helper"

class DS::ChoiceRowTest < ViewComponent::TestCase
  test "is a link with a path, and a button without" do
    render_inline DS::ChoiceRow.new(title: "New strategy", description: "Build your own", icon: "sliders-horizontal", href: "/new")
    assert_selector "a[href='/new']", text: /New strategy\s*Build your own/

    render_inline DS::ChoiceRow.new(title: "Quick", icon: "zap", type: "submit", name: "depth", value: "quick")
    assert_selector "button[type=submit][name=depth][value=quick]:not([aria-pressed])", text: "Quick"
  end

  test "says which is the current answer" do
    render_inline DS::ChoiceRow.new(title: "Tax bracket", icon: "chart-no-axes-column", active: true)
    assert_selector "button[type=button][aria-pressed=true]"
  end
end
