# A large button for one of a few ways forward, where each needs a line to
# explain it. Pressing it is the answer, with no separate step to confirm.
# For settings that sit among other fields use radio buttons, and for short
# labels DS::SegmentedControl.
#
# `active` marks the current answer; a controller that changes it should keep
# `aria-pressed` in step, which is also what the look follows.
class DS::ChoiceCard < DesignSystemComponent
  attr_reader :title, :description, :icon

  def initialize(title:, description:, icon:, active: nil, **opts)
    @title = title
    @description = description
    @icon = icon
    @active = active
    @opts = opts
  end

  def call
    tag.button(type: "button", "aria-pressed": (@active.to_s unless @active.nil?), **@opts.except(:class), class: class_names(
      "group/choice grid grid-cols-[auto_minmax(0,1fr)] sm:grid-cols-1 items-center sm:justify-items-center content-start gap-x-4 gap-y-1",
      "w-full sm:w-56 sm:min-h-48 p-4 sm:px-5 sm:py-7 rounded-2xl border border-secondary bg-container text-left sm:text-center",
      "hover:border-planning aria-pressed:border-planning aria-pressed:bg-planning/10 motion-safe:transition-colors",
      @opts[:class]
    )) do
      safe_join([
        tag.span(helpers.icon(icon, size: "lg", color: "current"),
                 class: "row-span-2 sm:row-span-1 sm:mb-3 flex items-center justify-center size-14 rounded-2xl bg-planning/10 text-planning"),
        tag.span(title, class: "self-end sm:self-auto text-base font-medium text-primary"),
        tag.span(description, class: "self-start sm:self-auto text-sm text-secondary")
      ])
    end
  end
end
