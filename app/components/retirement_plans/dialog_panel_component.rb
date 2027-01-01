# frozen_string_literal: true

# One item of the plan opened in a dialog, for what is added rather than changed
# beside its chart: its icon and name over its settings, with the ways to leave
# or save it always in reach. Goes inside a form that fills a DS::Dialog given
# DIALOG's options.
class RetirementPlans::DialogPanelComponent < ViewComponent::Base
  # One height for every step, so the buttons stay put as the steps change.
  DIALOG = { width: "lg", disable_click_outside: true, content_class: "h-full lg:h-190 overflow-hidden" }.freeze
  FORM_CLASS = "grow flex flex-col"

  # The item's name, as a field.
  renders_one :title
  # Beside the name, such as a way to delete the item.
  renders_one :actions

  attr_reader :dialog, :icon, :color, :heading, :save_text, :back_text, :back_href, :errors, :footer_data

  # @param dialog [DS::Dialog] the one it is in
  # @param color [String] a CSS color
  # @param heading [String] what the dialog is called by assistive tech
  # @param back_href [String, nil] where the item was chosen, in the same dialog
  # @param errors [Array<String>] why it was not saved
  # @param footer_data [Hash] data attributes for the row that saves it
  def initialize(dialog:, icon:, color:, heading:, save_text:, back_text: nil, back_href: nil, errors: [], footer_data: {})
    @dialog = dialog
    @icon = icon
    @color = color
    @heading = heading
    @save_text = save_text
    @back_text = back_text
    @back_href = back_href
    @errors = errors
    @footer_data = footer_data
  end
end
