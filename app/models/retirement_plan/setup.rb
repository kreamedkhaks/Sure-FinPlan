# A new plan put together from what its user says about it: their income, their
# spending and when they retire. Balances and the plan's rates come from what
# Sure already has; income never does, so a plan is set up with some or with
# the user saying there is none.
#
# Builds the plan without saving it, so it can be shown before it is made.
class RetirementPlan::Setup
  include ActiveModel::Model
  include ActiveModel::Attributes

  DEFAULT_RETIREMENT_AGE = 65
  # The rates and assumptions a new plan takes from the user's current one, so
  # that comparing the two compares their choices.
  ASSUMPTIONS = %w[end_age expected_annual_return inflation_rate safe_withdrawal_rate return_volatility success_target].freeze

  attr_reader :user, :as_of

  attribute :name, :string
  attribute :birth_year, :integer
  attribute :retirement_age, :integer
  attribute :end_age, :integer
  attribute :monthly_spending, :decimal
  attribute :no_income, :boolean, default: false

  validates :birth_year, :retirement_age, :end_age, numericality: { only_integer: true }
  validates :retirement_age, numericality: { greater_than: 0, less_than_or_equal_to: ->(setup) { setup.end_age || 120 } }, if: :retirement_age
  validates :monthly_spending, numericality: { greater_than: 0 }
  validate :says_what_comes_in
  validate :incomes_are_complete
  validate :plan_is_valid

  def initialize(user:, as_of:, **attributes)
    @user = user
    @as_of = as_of
    super(**attributes)
  end

  # What a new setup starts from.
  def self.start(user:, as_of:)
    new(user: user, as_of: as_of).tap do |setup|
      setup.birth_year = setup.base.birth_year
      setup.end_age = setup.base.end_age
      setup.retirement_age = DEFAULT_RETIREMENT_AGE
      spending = setup.base.living_costs_to_start_from(as_of: as_of) / 12
      setup.monthly_spending = spending.round if spending.round.positive?
      setup.incomes = [ RetirementPlan::Setup::Income.new ]
    end
  end

  # The plan this one takes its assumptions and accounts from: the main one,
  # unsaved when the user has none yet.
  def base
    @base ||= RetirementPlan.for(user)
  end

  def first_plan?
    base.new_record?
  end

  # The year of birth belongs to the user, so it is asked for only once.
  def asks_birth_year?
    base.birth_year.nil?
  end

  def incomes
    @incomes ||= []
  end

  attr_writer :incomes

  # As a form's fields send them, by position.
  def incomes_attributes=(attributes)
    @incomes = attributes.to_h.sort_by { |position, _| position.to_i }.map { |_, fields| RetirementPlan::Setup::Income.new(fields) }
  end

  def loans
    @loans ||= base.loan_lines(as_of: as_of)
  end

  # What the plan's income and spending come to this year.
  def projection
    plan.projection(as_of: as_of)
  end

  def plan
    @plan ||= build_plan
  end

  # Whether there is enough to show the plan.
  def save
    base.convert_assets(as_of: as_of)
    return false if invalid?

    RetirementPlan.transaction do
      base.update!(birth_year: birth_year) if base.persisted? && asks_birth_year?
      plan.save!
    end
    true
  rescue ActiveRecord::RecordNotUnique
    errors.add(:name, :taken)
    false
  end

  private
    def build_plan
      plan = RetirementPlan.new(
        user: user, name: name, main: first_plan?, own_income: true, streams_seeded_on: as_of, birth_year: birth_year,
        **base.attributes.slice(*ASSUMPTIONS), end_age: end_age, retirement_date: retirement_date
      )
      base.eligible_funding_accounts.where(id: base.funding_links.select(:account_id)).each { |account| plan.funding_links.build(account: account) } unless first_plan?
      incomes.each { |income| plan.streams.build(valued_on: as_of, **income.to_stream(birth_year: birth_year)) } unless no_income
      if monthly_spending
        plan.streams.build(kind: "expense", name: I18n.t("retirement_plans.streams.seeded.living_costs"), amount: monthly_spending.to_s, amount_period: "month", valued_on: as_of)
      end
      loans.each { |loan| plan.streams.build(**loan) }
      plan.streams.each(&:valid?)
      plan
    end

    # 1 January of the year the user reaches the age.
    def retirement_date
      Date.new(birth_year + retirement_age, 1, 1) if birth_year && retirement_age
    rescue Date::Error
      nil
    end

    def says_what_comes_in
      errors.add(:base, :no_income) if incomes.empty? && !no_income
    end

    def incomes_are_complete
      return if no_income || birth_year.nil?

      incomes.each_with_index do |income, index|
        stream = plan.streams[index]
        next if stream.valid?

        income.messages = stream.errors.full_messages
        errors.add(:base, :income, name: income.label, problems: income.messages.to_sentence)
      end
    end

    def plan_is_valid
      return if plan.valid?

      %i[name birth_year end_age].each do |attribute|
        plan.errors.where(attribute).each { |error| errors.add(attribute, error.type, **error.options) unless errors.include?(attribute) }
      end
    end
end
