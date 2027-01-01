# frozen_string_literal: true

# What can be added to a step of the plan, by group: each choice with its icon,
# its name and what it is for. Goes in a dialog.
class RetirementPlans::ChooserComponent < ViewComponent::Base
  # `color` is a CSS color, and each choice has a `key`, `name`, `hint` and `icon`.
  # A group without a name has no heading.
  Group = Data.define(:name, :color, :choices)

  attr_reader :groups, :frame, :search_text, :empty_text

  # @param address [Proc] gives the one a choice opens
  # @param frame [Symbol] the Turbo frame it opens in
  # @param search_text [String, nil] the search field's label, for a long list
  # @param empty_text [String, nil] said when a search finds nothing
  # @param columns [Integer] the most choices side by side, 1 to 3
  def initialize(groups:, address:, frame: :_top, search_text: nil, empty_text: nil, columns: 3)
    @groups = groups
    @address = address
    @frame = frame
    @search_text = search_text
    @empty_text = empty_text
    @columns = columns
  end

  def href(choice)
    @address.call(choice)
  end

  def list_classes
    class_names("grid grid-cols-1 gap-2", "@sm:grid-cols-2" => @columns > 1, "@xl:grid-cols-3" => @columns == 3)
  end
end
