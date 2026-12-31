# A row for one of a list of ways forward: an icon, a title, a line to explain
# it and an arrow. Pressing it is the answer, with no separate step to confirm.
# For two or three side by side use DS::ChoiceCard.
#
#   <%= render DS::ChoiceRow.new(title: t(".new"), description: t(".new_hint"), icon: "sliders-horizontal", href: new_path) %>
#   <%= render DS::ChoiceRow.new(title: t(".fast"), icon: "zap", type: "submit", name: "depth", value: "quick") %>
#
# A link with `href`, a button otherwise. Any other option goes on the element.
class DS::ChoiceRow < DesignSystemComponent
  attr_reader :title, :description, :icon, :href, :opts

  # @param active [Boolean, nil] whether it is the current answer, for a button
  def initialize(title:, icon:, description: nil, href: nil, active: nil, **opts)
    @title = title
    @description = description
    @icon = icon
    @href = href
    @active = active
    @opts = opts
  end

  def call
    attributes = opts.merge(class: class_names(
      "group/row flex items-center gap-4 w-full min-h-20 px-3 py-4 rounded-xl text-left focus-ring",
      "hover:bg-container-inset-hover aria-pressed:bg-planning/10 motion-safe:transition-colors", opts[:class]
    ))
    return helpers.link_to(row, href, **attributes) if href

    tag.button(row, type: "button", "aria-pressed": (@active.to_s unless @active.nil?), **attributes)
  end

  private
    def row
      safe_join([
        tag.span(helpers.icon(icon, color: "current"), class: "shrink-0 flex items-center justify-center size-11 rounded-xl bg-planning/10 text-planning"),
        tag.span(class: "min-w-0 grow") do
          safe_join([
            tag.span(title, class: "block text-base font-semibold text-primary"),
            (tag.span(description, class: "block text-sm text-secondary mt-0.5") if description)
          ].compact)
        end,
        helpers.icon("chevron-right", class: "shrink-0")
      ])
    end
end
