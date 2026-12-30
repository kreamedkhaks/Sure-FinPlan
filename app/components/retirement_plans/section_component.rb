# frozen_string_literal: true

# One step of a plan: its items in groups on the left, and what they come to
# over the years on the right. Every step's page is one of these, so they look
# and work alike. As `cards`, only the items, for a page that shows several steps
# at once. Formatting only: the figures come in as text.
class RetirementPlans::SectionComponent < ViewComponent::Base
  # What keeps the plan from being drawn, or a chart.
  renders_one :chart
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

  # `frame` is the Turbo frame `href` opens in.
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

  attr_reader :id, :groups, :figures, :chart_title, :chart_hint, :empty_text, :href

  # @param cards [Boolean] the items side by side as cards, without the figures
  # @param href [String, nil] the step's own page, which cards link to
  # @param empty_text [String, nil] said in place of the groups when there are none
  def initialize(id:, groups:, figures: [], chart_title: nil, chart_hint: nil, empty_text: nil, cards: false, href: nil)
    @id = id
    @groups = groups
    @figures = figures
    @chart_title = chart_title
    @chart_hint = chart_hint
    @empty_text = empty_text
    @cards = cards
    @href = href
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
