# frozen_string_literal: true

# A field for an amount or a percentage, with its unit and a pair of arrows.
# They, and the arrow keys, change it by an amount worth changing it by, through
# the `number-step` controller, which also groups the digits of an amount. Goes in a
# box of its own, such as a RetirementPlans::PanelRowComponent's.
class RetirementPlans::NumberFieldComponent < ViewComponent::Base
  # @param symbol [String, nil] of the currency, for an amount
  # @param step [Numeric, nil] what an arrow changes it by; by its size without one
  # @param fine [Boolean] whether a value under 100 goes by ones, for a field that
  #   is not always money
  def initialize(form:, field:, value:, symbol: nil, step: nil, min: nil, max: nil, fine: false, align: :right, **opts)
    @form = form
    @field = field
    @value = value
    @symbol = symbol
    @step = step
    @min = min
    @max = max
    @fine = fine
    @align = align
    @opts = opts
  end

  attr_reader :form, :field, :symbol

  def input_options
    actions = [ "keydown->number-step#key input->number-step#check change->number-step#show", @opts.dig(:data, :action) ].compact.join(" ")

    { label: false, inputmode: "decimal", autocomplete: "off", value: helpers.plan_number(@value), class: class_names("form-field__input tabular-nums", "text-right" => @align == :right),
      **@opts, data: { number_step_target: "input", **@opts.fetch(:data, {}), action: actions } }
  end

  def controller_data
    { controller: "number-step", number_step_step_value: @step, number_step_min_value: @min, number_step_max_value: @max, number_step_fine_value: (@fine || nil),
      number_step_grouped_value: (@step.nil? || nil), number_step_refused_value: t("planning.panel.not_a_number"), action: "formdata@document->number-step#send" }.compact
  end
end
