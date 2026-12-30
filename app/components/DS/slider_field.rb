# A number set by dragging a slider or by typing, whichever is quicker. For
# figures people know roughly, where seeing the scale helps; an exact amount
# someone copies from a document wants a plain field.
#
# `estimate` is what a blank field stands for: shown as a placeholder, with
# the slider resting on it, and submitted as blank so that the server decides.
# Without one, a field left empty goes back to the number it had.
#
# `name` is submitted as a plain number, whatever the locale the box shows it
# in. Both ways of changing it send a bubbling `input` event from that field.
class DS::SliderField < DesignSystemComponent
  UNITS = %i[money percent number].freeze
  TICKS = 6

  attr_reader :name, :label, :hint, :value, :estimate, :min, :max, :step, :unit, :suffix, :currency, :id

  # @param limit [Numeric, nil] the most the box takes, when that is more than
  #   the slider's scale reaches; the scale then grows to fit
  # @param ticks [Array, nil] the numbers written under the slider
  # @param hint_data [Hash] data attributes for the hint, for text that follows the value
  def initialize(name:, label:, min: 0, max:, step: 1, value: nil, estimate: nil, limit: nil, unit: :number, suffix: nil, currency: nil, hint: nil, hint_data: {}, ticks: nil, id: nil)
    @name = name
    @label = label
    @min = min
    @max = max
    @step = step
    @value = value.presence
    @estimate = estimate
    @limit = limit || max
    @unit = unit.to_sym
    raise ArgumentError, "unknown unit #{unit}" unless UNITS.include?(@unit)

    @suffix = suffix
    @currency = currency
    @hint = hint
    @hint_data = hint_data
    @ticks = ticks
    @id = id || name.gsub(/[^a-zA-Z0-9]+/, "_").delete_suffix("_")
  end

  attr_reader :limit, :hint_data

  def shown
    value || estimate || min
  end

  # Grown in whole multiples, so that the numbers under it stay round.
  def scale_max
    max * [ (shown / max.to_d).ceil, 1 ].max
  end

  def ticks
    @ticks || Array.new(TICKS) { |index| min + (scale_max - min) * index / (TICKS - 1).to_f }
  end

  def range_style
    share = scale_max == min ? 0 : ((shown.to_f - min) / (scale_max - min) * 100).clamp(0, 100).round(2)
    "--slider-fill: #{share}%"
  end

  def plain(number)
    helpers.number_with_precision(number, precision: 2, strip_insignificant_zeros: true, delimiter: "", separator: ".") if number
  end

  def controller_data
    {
      controller: "DS--slider-field", action: "turbo:morph-element->DS--slider-field#redraw:self", DS__slider_field_unit_value: unit, DS__slider_field_currency_value: currency,
      DS__slider_field_locale_value: I18n.locale, DS__slider_field_estimate_value: plain(estimate), DS__slider_field_limit_value: limit
    }.compact
  end
end
