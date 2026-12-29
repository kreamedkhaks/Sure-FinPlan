# One income as the setup asks for it, its timing given as an age: until when
# the user works, from when a benefit is paid, or when a single payment comes.
# Blank is the usual time, retirement for the first two.
class RetirementPlan::Setup::Income
  include ActiveModel::Model
  include ActiveModel::Attributes

  ONE_TIME = "one_time"
  TYPES = [ *RetirementPlan::Stream::INCOME_TYPES, ONE_TIME ].freeze
  # Passed on to the plan's line as they were typed.
  LINE_FIELDS = %i[amount amount_period tax_rate_percent growth_rate_percent contribution_rate_percent match_rate_percent match_up_to_percent].freeze

  attribute :income_type, :string, default: "salary"
  attribute :earner, :string, default: "you"
  attribute :amount_period, :string, default: "year"
  attribute :until_age, :integer
  attribute :from_age, :integer
  attribute :at_age, :integer
  (LINE_FIELDS - %i[amount_period]).each { |field| attribute field, :string }

  attr_accessor :messages

  def one_time?
    income_type == ONE_TIME
  end

  def label
    I18n.t("retirement_plans.income_types.#{income_type.presence_in(TYPES) || "other"}")
  end

  def to_stream(birth_year:)
    year_at = ->(age) { birth_year + age if birth_year && age }
    line = LINE_FIELDS.index_with { |field| public_send(field) }.merge(name: label, earner: earner, indexed: true)
    return line.merge(kind: "one_off_income", start_year: year_at.(at_age)) if one_time?

    span = if income_type.in?(RetirementPlan::Stream::WORK_TYPES)
      (year = year_at.(until_age)) ? { end_year: year - 1 } : { end_at_retirement: true }
    elsif income_type.in?(RetirementPlan::Stream::BENEFIT_TYPES)
      (year = year_at.(from_age)) ? { start_year: year } : { start_at_retirement: true }
    end
    line.merge(kind: "income", income_type: income_type, **span.to_h)
  end
end
