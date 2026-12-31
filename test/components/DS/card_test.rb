require "test_helper"

class DS::CardTest < ViewComponent::TestCase
  test "renders the shared card shell around yielded content" do
    render_inline(DS::Card.new) { "Panel body" }

    assert_selector "section.bg-container.rounded-xl.shadow-border-xs.p-5.flex.flex-col", text: "Panel body"
  end

  test "merges an extra class without dropping the shell" do
    render_inline(DS::Card.new(class: "items-center")) { "Panel body" }

    assert_selector "section.bg-container.items-center"
  end

  test "is a link as a whole with an href" do
    render_inline(DS::Card.new(href: "/plan", class: "gap-2", data: { turbo_frame: "drawer" })) { "Panel body" }

    assert_selector "a.bg-container.focus-ring.gap-2[href='/plan'][data-turbo-frame=drawer]", text: "Panel body"
    assert_no_selector "section"
  end

  test "forwards non-class options to the section tag" do
    render_inline(DS::Card.new(id: "budget-card")) { "Panel body" }

    assert_selector "section#budget-card"
  end
end
