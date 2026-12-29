# One of the conditions that make a milestone happen, joined to the ones before
# it by its `joiner`. See RetirementPlan::Timeline::Criterion for what each
# subject compares.
class RetirementPlan::MilestoneCriterion < ApplicationRecord
  include RetirementPlan::Anchored

  self.table_name = "retirement_plan_milestone_criteria"

  OPERATORS = {
    "year" => %w[in before],
    "age" => %w[in before],
    "milestone" => %w[at after before],
    "metric" => %w[reaches exceeds falls_to falls_below]
  }.freeze
  JOINERS = %w[and or].freeze
  METRICS = %w[net_worth savings debt spending].freeze
  TARGETS = %w[today future multiple].freeze
  OFFSET_LIMIT = 30
  # What each subject reads; the rest is cleared.
  FIELDS = {
    "year" => { year: nil }, "age" => { age: nil },
    "milestone" => { other_milestone_id: nil, at_retirement: false, offset_years: 0 },
    "metric" => { metric: nil, target: nil, amount: nil }
  }.freeze

  belongs_to :milestone, class_name: "RetirementPlan::Milestone", inverse_of: :criteria
  anchors :other, milestone: :other_milestone, retirement: :at_retirement

  before_validation :clear_other_subjects

  validates :subject, inclusion: { in: OPERATORS.keys }
  validates :joiner, inclusion: { in: JOINERS }
  validates :operator, inclusion: { in: ->(criterion) { OPERATORS.fetch(criterion.subject, []) } }
  validates :year, numericality: { only_integer: true, in: 1900..2200 }, if: -> { subject == "year" }
  validates :age, numericality: { only_integer: true, in: 0..120 }, if: -> { subject == "age" }
  with_options if: -> { subject == "metric" } do
    validates :metric, inclusion: { in: METRICS }
    validates :target, inclusion: { in: TARGETS }
    validates :amount, numericality: { greater_than_or_equal_to: 0 }
  end
  with_options if: -> { subject == "milestone" } do
    validates :offset_years, numericality: { only_integer: true, in: -OFFSET_LIMIT..OFFSET_LIMIT }
    validate :names_another_milestone_of_the_plan
  end

  def to_timeline
    RetirementPlan::Timeline::Criterion.new(
      subject: subject == "age" ? "year" : subject, operator: operator, joiner: joiner,
      year: subject == "age" ? milestone.retirement_plan.birth_year&.+(age) : year,
      milestone_id: other_anchor, offset: offset_years, metric: metric, target: target, amount: amount
    )
  end

  # Follows a year instead of a milestone about to go: the one it had.
  def settle!(moment)
    year = moment.from + offset_years + (operator == "after" ? 1 : 0)
    update!(subject: "year", operator: operator == "before" ? "before" : "in", year: year)
  end

  private
    def clear_other_subjects
      FIELDS.except(subject).each_value { |fields| assign_attributes(fields) }
      self.offset_years ||= 0
    end

    def names_another_milestone_of_the_plan
      return if at_retirement
      return errors.add(:other_milestone, :blank) if other_milestone_id.blank?

      plan = milestone.retirement_plan
      if other_milestone_id == milestone_id || !plan.custom_milestones.exists?(id: other_milestone_id)
        errors.add(:other_milestone, :invalid)
      elsif offset_years.to_i.negative? && !plan.dated_milestone?(other_milestone_id)
        errors.add(:offset_years, :before_an_amount)
      end
    end
end
