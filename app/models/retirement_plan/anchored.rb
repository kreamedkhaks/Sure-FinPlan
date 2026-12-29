# A record that can name one of its plan's milestones, or retirement, through
# one attribute: "retirement", a milestone's id, or nil for neither. Stored as
# a foreign key and a flag, so a milestone something names cannot vanish.
module RetirementPlan::Anchored
  extend ActiveSupport::Concern

  class_methods do
    def anchors(name, milestone:, retirement:)
      belongs_to milestone, class_name: "RetirementPlan::Milestone", optional: true

      define_method(:"#{name}_anchor") do
        public_send(retirement) ? RetirementPlan::Timeline::RETIREMENT : public_send(:"#{milestone}_id")
      end

      # Anything that is not a milestone's id, as a form's "a year" is not,
      # names none.
      define_method(:"#{name}_anchor=") do |value|
        public_send(:"#{retirement}=", value == RetirementPlan::Timeline::RETIREMENT)
        public_send(:"#{milestone}_id=", value)
      end
    end
  end
end
