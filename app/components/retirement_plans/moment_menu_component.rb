# frozen_string_literal: true

# The one way Planning asks when something is: a button that says when, and a menu
# with a search that also takes an age or a date, the plan's milestones, a month
# picked by its year, and an age. What is chosen goes to hidden fields, through the
# `moment-menu` controller, which says `moment-menu:changed` for the form to follow.
#
# A form keeps a moment as a year with or without its month, or as one date
# ("2031-04"). Give it an `anchor` field wherever there are `marks`, so that a
# milestone is followed wherever it moves: without one its month is copied.
class RetirementPlans::MomentMenuComponent < ViewComponent::Base
  # Where no moment is chosen: what that means, such as the end of the plan.
  # `detail` is said beside it.
  Unset = Data.define(:text, :icon, :detail) do
    def initialize(text:, icon:, detail: nil)
      super
    end
  end

  YEARS_AHEAD = 50

  # How the choice of a milestone is refined, under the milestones.
  renders_one :link

  attr_reader :form, :id, :fields, :unset, :marks, :from, :to, :blank_month, :text, :milestones_url, :anchor_data

  # @param id [String] the button's, for its label
  # @param fields [Hash] the form's own: `year:` and `month:`, or `date:`, and `anchor:`
  # @param unset [Unset, nil] none where a moment has to be chosen
  # @param marks [Array<RetirementPlans::TimelineComponent::Mark>]
  # @param from [Date] the first month to choose, and `to` the last
  # @param slider [Range, nil] the years its slider goes through
  # @param blank_month [Integer, nil] the month a year without one stands for
  # @param birth [Array(Integer, Integer), nil] the user's year and month of birth
  # @param text [String, nil] what the button says at first, where it isn't plain
  # @param month_only [Boolean] only the month to pick, without the list
  # @param required [Boolean] nothing is worked out until one is chosen
  # @param wide [Boolean] the full width, with the age or the date beside it
  # @param milestones_url [String, nil] where a new milestone is saved
  # @param shared_picker [Boolean] the planner's stream menus have identical date and age controls
  def initialize(form:, id:, fields:, unset: nil, marks: [], from: Date.new(1900, 1, 1), to: Date.new(2200, 12, 1), slider: nil, shared_picker: false,
                 blank_month: nil, birth: nil, text: nil, month_only: false, required: false, wide: false, milestones_url: nil, anchor_data: {})
    @form = form
    @id = id
    @fields = fields
    @unset = unset
    @marks = marks
    @from = from
    @to = to
    @slider = slider
    @blank_month = blank_month
    @birth = birth if birth&.first
    @text = text
    @month_only = month_only
    @required = required
    @wide = wide
    @milestones_url = milestones_url
    @anchor_data = anchor_data
    @shared_picker = shared_picker
  end

  # Submitted fields and milestone choices remain available for undo even
  # before a menu is opened. Only the unnamed picker controls are shared.
  def picker_panels(&block)
    return capture(&block) unless @shared_picker

    unless helpers.content_for?(:plan_stream_picker)
      helpers.content_for(:plan_stream_picker, capture(&block))
    end
    tag.template(data: { moment_menu_target: "picker" })
  end

  def wide?
    @wide
  end

  # Without anything else to choose from, the menu is the month itself.
  def list?
    !@month_only && (unset.present? || marks.any? || ages?)
  end

  def ages?
    @birth.present?
  end

  def months?
    fields.key?(:month) || fields.key?(:date)
  end

  def birth_year
    @birth&.first
  end

  def birth_month
    @birth&.last || 1
  end

  def slider
    @slider || (Date.current.year..Date.current.year + YEARS_AHEAD)
  end

  # Those with a place first, in order.
  def sorted_marks
    marks.sort_by { |mark| [ mark.from || Float::INFINITY, mark.name ] }
  end

  def button_text
    text || anchored&.name || (helpers.stream_month(*date) if date) || unset&.text || t("planning.moment.choose")
  end

  def button_icon
    return anchored.icon if anchored

    date || unset.nil? ? "calendar" : unset.icon
  end

  # As "Jan YEAR", for the controller to fill in.
  def month_texts
    (1..12).map { |month| helpers.stream_month(2000, month).sub("2000", "YEAR") }
  end

  def value_of(name)
    form.object.public_send(fields.fetch(name)) if fields.key?(name)
  end

  # Undone with the rest of a panel, though it is hidden.
  def field_tag(name, **data)
    value = value_of(name)
    value = value.strftime("%Y-%m") if value.respond_to?(:strftime)
    form.hidden_field fields.fetch(name), value: value, required: (true if @required && name != :month), data: { moment_menu_target: name, plan_panel_chosen: true, **data, action: [ "change->moment-menu#show", data[:action] ].compact.join(" ") }
  end

  def option_tag(anchor: "", year: nil, month: nil, hidden: false, **data, &block)
    tag.button(type: "button", hidden: hidden, class: option_classes,
               data: { moment_menu_target: "option", anchor: anchor, year: year, month: month, action: "moment-menu#choose DS--popover#close", **data }, &block)
  end

  def panel_tag(panel, icon:, name:)
    tag.button(type: "button", class: option_classes, data: { moment_menu_target: "way", panel: panel, action: "moment-menu#open" }) do
      safe_join([ option_content(icon: icon, name: name), helpers.icon("chevron-right", size: "sm") ])
    end
  end

  def option_content(icon:, name:, detail: nil, badge: nil)
    safe_join([
      tag.span(icon && helpers.icon(icon, size: "xs", color: "current"), class: class_names("w-6 h-6 shrink-0 rounded-md flex items-center justify-center", badge ? "#{badge} text-inverse" : "text-secondary"), data: { slot: "icon" }),
      tag.span(name, class: "grow min-w-0", data: { slot: "name" }),
      tag.span(detail, class: "text-xs text-secondary tabular-nums whitespace-nowrap", data: { slot: "detail" })
    ])
  end

  def mark_detail(mark)
    mark.year ? helpers.stream_month(mark.year, mark.month || 1) : t("planning.panel.not_reached")
  end

  def big_number(**options)
    tag.input(type: "number", autocomplete: "off", class: "form-field__input text-center text-2xl font-semibold tabular-nums", **options)
  end

  private
    def option_classes
      "flex items-center gap-3 w-full min-h-11 px-2 rounded-md text-left text-sm text-primary hover:bg-container-inset-hover aria-pressed:font-semibold aria-pressed:bg-container-inset focus-ring"
    end

    def anchored
      marks.find { |mark| mark.id == value_of(:anchor) } if fields.key?(:anchor) && value_of(:anchor)
    end

    # The year and month in the fields; nil without.
    def date
      return value_of(:date).then { |date| [ date.year, date.month ] if date.respond_to?(:year) } if fields.key?(:date)

      year = value_of(:year).presence&.to_i
      [ year, (value_of(:month).presence&.to_i || blank_month || 1 if months?) ] if year
    end
end
