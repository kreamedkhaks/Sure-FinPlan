# Where someone is in a short run of screens, as a dot for each. The dots go
# back to a screen already seen, so a controller that moves between screens
# keeps `aria-current` on the current one and `disabled` on those still ahead.
class DS::StepDots < DesignSystemComponent
  attr_reader :steps, :label, :current, :reached

  # @param steps [Array<String>] each screen's name, read out and shown on hover
  # @param dot_data [Hash] data attributes for every dot, for the controller
  def initialize(steps:, label:, current: 0, reached: current, dot_data: {})
    @steps = steps
    @label = label
    @current = current
    @reached = reached
    @dot_data = dot_data
  end

  def call
    tag.nav(class: "flex", "aria-label": label) do
      safe_join(steps.each_with_index.map { |step, index| dot(step, index) })
    end
  end

  private
    def dot(step, index)
      tag.button(type: "button", class: "group/dot relative flex items-center justify-center w-5 sm:w-6.5 aria-[current=step]:w-8 sm:aria-[current=step]:w-10 h-11 focus-ring rounded-md",
                 "aria-label": step, "aria-current": ("step" if index == current), disabled: index > reached, data: @dot_data) do
        safe_join([
          tag.span(class: "h-2 w-2 rounded-full bg-planning/45 group-disabled/dot:bg-toggle-track group-aria-[current=step]/dot:w-6 group-aria-[current=step]/dot:bg-planning motion-safe:transition-all"),
          tag.span(step, "aria-hidden": true, class: "hidden group-enabled/dot:group-hover/dot:block group-focus-visible/dot:block absolute top-10 z-10 px-2 py-1 rounded-md bg-inverse text-inverse text-xs whitespace-nowrap")
        ])
      end
    end
end
