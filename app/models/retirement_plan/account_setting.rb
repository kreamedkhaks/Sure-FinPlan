# How a plan treats one of the accounts it draws on: what it grows by, what it
# costs, when its money can be used, whose it is and what was paid into it. An
# account without one grows at the plan's rate, costs nothing and goes by its
# kind's own rules. A property has only a growth rate.
#
# Mirrors the database checks.
class RetirementPlan::AccountSetting < ApplicationRecord
  self.table_name = "retirement_plan_account_settings"

  # "usual" is what RetirementPlan::AccountSuggestion says of the account, and
  # "open" any time whatever it is. "penalty" gives up part of what is taken out before `access_age`; "locked"
  # cannot be used until then, and "never" not at all.
  ACCESSES = %w[usual open penalty locked never].freeze
  AGED_ACCESSES = %w[penalty locked].freeze
  ACCESS_AGES = 18..100
  FEE_LIMIT = BigDecimal("0.2")
  DIVIDEND_LIMIT = BigDecimal("0.2")
  # Nil goes by who has the account in Sure.
  OWNERS = %w[you partner both].freeze

  belongs_to :retirement_plan
  belongs_to :account

  normalizes :owner, with: ->(owner) { owner.presence }
  before_validation :drop_settings_of_other_accesses

  validates :account_id, uniqueness: { scope: :retirement_plan_id }
  validates :growth_rate, numericality: { greater_than: -1, less_than_or_equal_to: 1 }, allow_nil: true
  validates :fee_rate, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: FEE_LIMIT }
  # The part of the growth paid out each year. Nil is the usual one.
  validates :dividend_rate, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: DIVIDEND_LIMIT }, allow_nil: true
  validates :access, inclusion: { in: ACCESSES }
  validates :access_age, numericality: { only_integer: true, in: ACCESS_AGES }, if: :aged?
  validates :penalty_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }
  validates :owner, inclusion: { in: OWNERS }, allow_nil: true
  # What was paid into a Roth, or for what a taxable account holds, in the
  # account's currency. Nil is not known.
  validates :paid_in, numericality: { greater_than_or_equal_to: 0, less_than: 10**15 }, allow_nil: true
  validate :percent_inputs_are_numbers
  validate :account_is_in_the_plan, if: :will_save_change_to_account_id?

  # Entered in percent. A blank growth rate is the plan's, and a blank dividend
  # rate the usual one; a blank fee or penalty is none. Input that is no number is refused, not read as zero.
  %i[growth_rate fee_rate penalty_rate dividend_rate].each do |attribute|
    define_method(:"#{attribute}_percent") do
      percent_inputs.fetch(attribute) { public_send(attribute)&.*(100) }
    end

    define_method(:"#{attribute}_percent=") do |percent|
      parsed = BigDecimal(percent.to_s.strip, exception: false)
      parsed || percent.blank? ? percent_inputs.delete(attribute) : percent_inputs[attribute] = percent
      public_send(:"#{attribute}=", parsed ? parsed / 100 : (0 unless attribute.in?(%i[growth_rate dividend_rate])))
    end
  end

  def aged?
    access.in?(AGED_ACCESSES)
  end

  # Whether it says nothing an account without one would not.
  def default?
    growth_rate.nil? && fee_rate.zero? && access == "usual" && owner.nil? && paid_in.nil? && dividend_rate.nil?
  end

  # Takes the growth suggested for its account, going by what that is.
  def suggest(inflation_rate:)
    self.growth_rate = suggestion.growth_rate(inflation_rate: inflation_rate)
    self
  end

  # When its money can be used, as a RetirementPlan::AccountSuggestion::Access.
  def access_terms
    access == "usual" ? suggestion.access : RetirementPlan::AccountSuggestion::Access.new(kind: access, age: access_age, penalty_rate: penalty_rate)
  end

  # Whether what was paid in changes how its money is taxed or when it can be
  # used.
  def paid_in_counts?
    suggestion.layered? || (account.accountable_type != "Depository" && suggestion.kind != :retirement && !account.tax_advantaged?)
  end

  # The account's RetirementPlan::AccountSuggestion.
  def suggestion
    @suggestion ||= RetirementPlan::AccountSuggestion.new(account)
  end

  private
    def percent_inputs
      @percent_inputs ||= {}
    end

    def percent_inputs_are_numbers
      percent_inputs.each_key { |attribute| errors.add(:"#{attribute}_percent", :not_a_number) }
    end

    def drop_settings_of_other_accesses
      self.access_age = nil unless aged?
      return if access == "penalty"

      self.penalty_rate = 0
      percent_inputs.delete(:penalty_rate)
    end

    def account_is_in_the_plan
      return if account.nil? || retirement_plan.nil?
      return if retirement_plan.eligible_funding_accounts.exists?(id: account.id)
      return if retirement_plan.homes.exists?(id: account.id) && fee_rate.zero? && access == "usual"

      errors.add(:account, :invalid)
    end
end
