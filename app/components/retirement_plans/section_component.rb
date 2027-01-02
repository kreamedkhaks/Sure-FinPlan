# frozen_string_literal: true

# One step of a plan: its items in groups on the left, and what they come to
# over the years on the right. Every step's page is one of these, so they look
# and work alike. As `cards`, only the items, for a page that shows several steps
# at once. Formatting only: the figures come in as text.
class RetirementPlans::SectionComponent < ViewComponent::Base
  ITEM_FRAME = "plan-section-item"
  FRAME = "plan-section"
  # How far the other items step back on the chart while one is being changed.
  BEHIND = 0.4

  # The opacity of the nth item of one color on a chart where one is `selected`.
  def self.opacity_beside(index, selected:)
    selected ? 1 : (RetirementPlans::ProjectionChartComponent.fade(index) * BEHIND).round(2)
  end

  # The amounts to draw as dashes beside `amounts`: none where nothing moved.
  def self.compared(before, amounts)
    before unless before == amounts
  end

  # What the step comes to, beside its items.
  renders_one :outlook, RetirementPlans::SectionOutlookComponent
  # The item being added or changed, in place of the list.
  renders_one :panel
  # Over the groups, in line with them.
  renders_one :lead
  # Under the groups, for a setting or a note.
  renders_one :footer

  # `color` is a CSS color, `total` what the group comes to, and `weight` its
  # percentage of the whole; nil without one, which draws no bar. `add` is a
  # Link.
  Group = Data.define(:key, :name, :color, :total, :weight, :items, :add) do
    def initialize(key:, name:, color:, items:, total: nil, weight: nil, add: nil)
      super
    end
  end

  # `frame` is the Turbo frame `href` opens in: the step's own, unless it says
  # otherwise.
  Item = Data.define(:id, :name, :summary, :icon, :amount, :href, :frame) do
    def initialize(id:, name:, summary:, icon:, amount: nil, href: nil, frame: nil)
      super
    end
  end

  Link = Data.define(:text, :href, :frame) do
    def initialize(text:, href:, frame: :modal)
      super
    end
  end

  Figure = Data.define(:label, :value, :hint) do
    def initialize(label:, value:, hint: nil)
      super
    end
  end

  attr_reader :id, :groups, :add, :empty_text, :href

  # @param item_frame [Boolean] open an item in place of the list and reuse the chart
  # @param cards [Boolean] the items side by side as cards, without the figures
  # @param href [String, nil] the step's own page, which cards link to
  # @param add [Link, nil] the way to add an item, under all of the groups
  # @param empty_text [String, nil] said in place of the groups when there are none
  def initialize(id:, groups:, add: nil, empty_text: nil, cards: false, href: nil, item_frame: false)
    @id = id
    @groups = groups
    @add = add
    @empty_text = empty_text
    @cards = cards
    @href = href
    @item_frame = item_frame
  end

  def item_list(&block)
    classes = "min-w-0 space-y-8"
    return tag.div(class: classes, &block) unless @item_frame

    helpers.turbo_frame_tag(ITEM_FRAME, class: "block #{classes}", target: "_top", data: { turbo_action: "advance" }, &block)
  end

  def cards?
    @cards
  end

  def item_tag(item, &block)
    classes = class_names("flex items-center gap-3", cards? ? "h-full p-4 rounded-xl bg-container shadow-border-xs" : "-mx-2 px-2 py-3 rounded-lg")
    data = { section_item: item.id, turbo_frame: item.frame }.compact
    return tag.div(class: classes, data: data, &block) if item.href.nil?

    link_to item.href, class: class_names(classes, "hover:bg-container-inset-hover focus-ring transition-colors"), data: data, &block
  end

  def render_item(item, group)
    item_tag(item) do
      safe_join([
        render(DS::FilledIcon.new(icon: item.icon, hex_color: group.color, size: "lg", rounded: true)),
        tag.span(class: "min-w-0 grow") do
          safe_join([ tag.span(item.name, class: "block text-sm font-medium text-primary truncate"), tag.span(item.summary, class: "block text-xs text-secondary") ])
        end,
        (tag.span(item.amount, class: "text-sm font-medium text-primary tabular-nums whitespace-nowrap privacy-sensitive") if item.amount),
        (helpers.icon("chevron-right", size: "sm") if item.href)
      ].compact)
    end
  end
end
