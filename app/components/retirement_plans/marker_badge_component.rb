# frozen_string_literal: true

# The round badge that stands for a marker on the projection chart and in the
# milestone list. Decorative: the name is given beside it.
class RetirementPlans::MarkerBadgeComponent < ViewComponent::Base
  BACKGROUNDS = { planning: "bg-planning", success: "bg-success", warning: "bg-warning", neutral: "bg-container-inset" }.freeze
  SIZES = { sm: { box: "w-6 h-6", icon: "xs" }, md: { box: "w-8 h-8", icon: "sm" } }.freeze

  def initialize(marker:, size: :md)
    @marker = marker
    @size = SIZES.fetch(size)
  end

  def call
    tag.span(helpers.icon(@marker.icon, size: @size[:icon], color: "current"),
             class: class_names("rounded-full flex items-center justify-center", @size[:box], BACKGROUNDS.fetch(@marker.tone),
                                @marker.tone == :neutral ? "text-secondary" : "text-inverse"),
             aria: { hidden: true })
  end
end
