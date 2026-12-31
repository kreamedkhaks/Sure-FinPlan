# frozen_string_literal: true

# What can be added to a step of the plan, by group: each choice with its icon,
# its name and what it is for. Goes in a dialog.
class RetirementPlans::ChooserComponent < ViewComponent::Base
  # `color` is a CSS color, and each choice has a `key`, `name`, `hint` and `icon`.
  Group = Data.define(:name, :color, :choices)

  attr_reader :groups

  # @param address [Proc] gives the one a choice opens
  def initialize(groups:, address:)
    @groups = groups
    @address = address
  end

  def href(choice)
    @address.call(choice)
  end
end
