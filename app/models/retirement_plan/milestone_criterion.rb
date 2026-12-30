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
  # What an amount is compared with: figures of the whole plan, or what one
  # account holds.
  FIGURES = %w[net_worth savings debt spending].freeze
  METRICS = [ *FIGURES, "account" ].freeze
  TARGETS = %w[today future multiple].freeze
  OFFSET_LIMIT = 30
  # What each subject reads; the rest is cleared.
  FIELDS = {
    "year" => { year: nil, month: nil }, "age" => { age: nil },
    "milestone" => { other_milestone_id: nil, at_retirement: false, offset_years: 0 },
    "metric" => { metric: nil, account_id: nil, target: nil, amount: nil }
  }.freeze

  belongs_to :milestone, class_name: "RetirementPlan::Milestone", inverse_of: :criteria
  belongs_to :account, optional: true
  anchors :other, milestone: :other_milestone, retirement: :at_retirement

  before_validation :clear_other_subjects

  validates :subject, inclusion: { in: OPERATORS.keys }
  validates :joiner, inclusion: { in: JOINERS }
  validates :operator, inclusion: { in: ->(criterion) { OPERATORS.fetch(criterion.subject, []) } }
  validates :year, numericality: { only_integer: true, in: 1900..2200 }, if: -> { subject == "year" }
  # Blank is January.
  validates :month, numericality: { only_integer: true, in: 1..12 }, allow_nil: true, if: -> { subject == "year" }
  validates :age, numericality: { only_integer: true, in: 0..120 }, if: -> { subject == "age" }
  with_options if: -> { subject == "metric" } do
    validates :metric, inclusion: { in: METRICS }
    validates :target, inclusion: { in: TARGETS }
    validates :amount, numericality: { greater_than_or_equal_to: 0 }
    validate :follows_an_account_that_can_fund_the_plan, if: -> { metric == "account" }
  end
  with_options if: -> { subject == "milestone" } do
    validates :offset_years, numericality: { only_integer: true, in: -OFFSET_LIMIT..OFFSET_LIMIT }
    validate :names_another_milestone_of_the_plan
  end

  # The metric and its account as one choice: a figure, or an account's id.
  def measure
    metric == "account" ? account_id : metric
  end

  def measure=(value)
    figure = value.in?(FIGURES) || value.blank?
    self.metric = figure ? value.presence : "account"
    self.account_id = figure ? nil : value
  end

  # An age is reached in the month of birth.
  def to_timeline
    plan = milestone.retirement_plan
    RetirementPlan::Timeline::Criterion.new(
      subject: subject == "age" ? "year" : subject, operator: operator, joiner: joiner,
      year: subject == "age" ? plan.birth_year&.+(age) : year, month: (subject == "age" ? plan.birth_month : month) || 1,
      milestone_id: other_anchor, offset: offset_years, metric: metric, target: target, amount: amount, account_id: account_id
    )
  end

  # Follows a month instead of a milestone about to go: the one it had.
  def settle!(moment)
    date = RetirementPlan::Timeline.date_of(moment.from + (offset_years + (operator == "after" ? 1 : 0)) * 12)
    update!(subject: "year", operator: operator == "before" ? "before" : "in", **date)
  end

  private
    def clear_other_subjects
      FIELDS.except(subject).each_value { |fields| assign_attributes(fields) }
      self.offset_years ||= 0
      self.account_id = nil unless metric == "account"
    end

    # Only a new choice is checked, so a milestone can still be edited after
    # its account stops funding plans.
    def follows_an_account_that_can_fund_the_plan
      return errors.add(:measure, :blank) if account_id.blank?
      return unless new_record? || account_id_changed?

      errors.add(:measure, :invalid) unless milestone.retirement_plan.eligible_funding_accounts.exists?(id: account_id)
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
