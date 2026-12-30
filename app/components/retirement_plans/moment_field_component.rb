# frozen_string_literal: true

# When a line of the plan starts or ends, as one button that opens every way to
# say so: now or the end of the plan, a milestone and years from it, an age, or
# a month. Goes in a form with the `plan-timeline` controller, which writes what
# is chosen to the fields here and says it on the button.
class RetirementPlans::MomentFieldComponent < ViewComponent::Base
  YEARS = (1900..2200)

  # @param side [Symbol] :start or :end
  # @param marks [Array<RetirementPlans::TimelineComponent::Mark>]
  # @param text [String] when it is, in words
  # @param new_milestones [Boolean] whether the plan is there to add one to
  def initialize(form:, side:, marks:, text:, new_milestones: true)
    @form = form
    @side = side
    @marks = marks
    @text = text
    @new_milestones = new_milestones
  end

  attr_reader :form, :side, :marks, :text

  def new_milestones?
    @new_milestones
  end

  # Nothing chosen: from now, or to the end of the plan.
  def open_text
    t("retirement_plans.streams.form.#{side == :start ? "start" : "end"}_year_placeholder")
  end

  def open_icon
    side == :start ? "play" : "flag"
  end

  def chosen_icon
    anchor = form.object.public_send(:"#{side}_anchor")
    return marks.find { |mark| mark.id == anchor }&.icon || "flag" if anchor

    form.object.public_send(:"#{side}_year") ? "calendar" : open_icon
  end

  def edges
    RetirementPlan::Stream.const_get("#{side.upcase}_EDGES").map { |edge| [ text_of("edges.#{edge}"), edge ] }
  end

  def when_text(mark)
    mark.year ? helpers.stream_month(mark.year, (mark.month unless mark.month == 1)) : t("planning.panel.not_reached")
  end

  def text_of(key)
    t("retirement_plans.streams.form.#{key}")
  end

  def field(name)
    :"#{side}_#{name}"
  end

  def option_tag(anchor: "", hidden: false, &block)
    tag.button(type: "button", hidden: hidden, class: "flex items-center gap-3 w-full min-h-11 px-2 rounded-md text-left text-sm text-primary hover:bg-container-inset-hover aria-pressed:font-semibold aria-pressed:bg-container-inset focus-ring",
               data: { plan_timeline_target: "option", side: side, anchor: anchor, action: "plan-timeline#choose DS--popover#close" }, &block)
  end

  def option_content(icon:, name:, date: nil, badge: nil)
    safe_join([
      tag.span(icon && helpers.icon(icon, size: "xs", color: "current"), class: class_names("w-6 h-6 shrink-0 rounded-md flex items-center justify-center", badge ? "#{badge} text-inverse" : "text-secondary"), data: { slot: "icon" }),
      tag.span(name, class: "grow min-w-0", data: { slot: "name" }),
      tag.span(date, class: "text-xs text-secondary tabular-nums whitespace-nowrap", data: { slot: "date" })
    ])
  end
end
