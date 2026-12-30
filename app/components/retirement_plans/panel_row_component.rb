# frozen_string_literal: true

# A setting on one line of a RetirementPlans::PanelComponent: what it is on the
# left, and its field on the right.
class RetirementPlans::PanelRowComponent < ViewComponent::Base
  WIDTHS = { narrow: "w-28", wide: "w-44", none: nil }.freeze

  # @param field [String, nil] the id of the field the label is for
  # @param width [Symbol] of the field's box; :none for a field without one
  # @param unit [String, nil] said after the field, such as "%"
  def initialize(label:, field: nil, hint: nil, width: :narrow, unit: nil, icon: nil, color: nil, hint_data: {}, **opts)
    @label = label
    @field = field
    @hint = hint
    @width = WIDTHS.fetch(width)
    @unit = unit
    @icon = icon
    @color = color
    @hint_data = hint_data
    @opts = opts
  end

  def call
    tag.div(class: "py-3", **@opts) do
      tag.div(class: "flex items-center gap-3 min-h-10") do
        safe_join([
          (render(DS::FilledIcon.new(icon: @icon, hex_color: @color, size: "lg")) if @icon),
          tag.div(class: "grow min-w-0") do
            safe_join([
              tag.label(@label, for: @field, class: "block text-sm font-medium text-primary"),
              (tag.p(@hint, class: "text-xs text-secondary", data: @hint_data) if @hint || @hint_data.any?)
            ].compact)
          end,
          tag.div(class: "flex items-center gap-2 shrink-0") do
            safe_join([ @width ? tag.div(content, class: "form-field #{@width}") : content, (tag.span(@unit, class: "text-sm text-secondary") if @unit) ].compact)
          end
        ].compact)
      end
    end
  end
end
