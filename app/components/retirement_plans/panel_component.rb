# frozen_string_literal: true

# One item of the plan opened for changes, in place of its step's list: the rows
# asked for most, then a section for each further step, the first of them open.
# Given a dialog, one still to be added fills that instead, over whatever page it
# is added from.
# Goes inside a form, with the `plan-panel` controller around both it and the
# chart it draws again.
class RetirementPlans::PanelComponent < ViewComponent::Base
  # Options for the DS::Dialog it goes in.
  DIALOG = { **RetirementPlans::DialogPanelComponent::DIALOG, data: { controller: "plan-panel" } }.freeze

  # A step's fields. `data` goes on its section, such as what decides in the form
  # whether the step applies.
  class Step < ViewComponent::Base
    attr_reader :key, :icon, :label, :summary, :hidden, :data

    def initialize(key:, icon:, label:, summary:, hidden: false, data: {})
      @key = key
      @icon = icon
      @label = label
      @summary = summary
      @hidden = hidden
      @data = data
    end

    def call
      content
    end
  end

  # The item's name, as a field.
  renders_one :title
  # Beside the name, such as a way to delete the item.
  renders_one :actions
  renders_many :steps, Step

  attr_reader :icon, :color, :back_text, :back_href, :errors, :dialog, :heading

  # @param color [String] a CSS color
  # @param added [Boolean] whether the item is still to be added, and so has
  #   nothing saved to go back to
  # @param not_added_text [String, nil] what is said over the way to add it
  # @param not_saved_text [String, nil] what is said over the way to keep a
  #   change, where no chart shows the saved plan as dashes
  # @param errors [Array<String>] why it was not saved
  # @param dialog [DS::Dialog, nil] the one it is in
  # @param heading [String, nil] what the dialog is called by assistive tech
  def initialize(icon:, color:, back_text:, back_href:, save_text:, added: false, not_added_text: nil, not_saved_text: nil, errors: [], dialog: nil, heading: nil)
    @icon = icon
    @color = color
    @back_text = back_text
    @back_href = back_href
    @save_text = save_text
    @added = added
    @not_added_text = not_added_text
    @not_saved_text = not_saved_text
    @errors = errors
    @dialog = dialog
    @heading = heading
  end

  def added?
    @added
  end

  def save_text
    added? ? @save_text : t("retirement_plans.inputs.keep")
  end

  def status_text
    added? ? @not_added_text || t("planning.panel.not_added") : @not_saved_text || t("planning.panel.not_saved")
  end

  # Whether what is in the fields differs from what is saved, before any change.
  def unsaved?
    added? || errors.any?
  end
end
