# How a plan treats one of the accounts it draws on: what it grows by, what it
# costs, and when its money can be used. An account without one grows at the
# plan's rate, costs nothing and is always open. A property has only a growth rate.
#
# Mirrors the database checks.
class RetirementPlan::AccountSetting < ApplicationRecord
  self.table_name = "retirement_plan_account_settings"

  # "penalty" gives up part of what is taken out before `access_age`; "locked"
  # cannot be used until then, and "never" not at all.
  ACCESSES = %w[open penalty locked never].freeze
  AGED_ACCESSES = %w[penalty locked].freeze
  ACCESS_AGES = 18..100
  FEE_LIMIT = BigDecimal("0.2")

  belongs_to :retirement_plan
  belongs_to :account

  before_validation :drop_settings_of_other_accesses

  validates :account_id, uniqueness: { scope: :retirement_plan_id }
  validates :growth_rate, numericality: { greater_than: -1, less_than_or_equal_to: 1 }, allow_nil: true
  validates :fee_rate, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: FEE_LIMIT }
  validates :access, inclusion: { in: ACCESSES }
  validates :access_age, numericality: { only_integer: true, in: ACCESS_AGES }, if: :aged?
  validates :penalty_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }
  validate :percent_inputs_are_numbers
  validate :account_is_in_the_plan, if: :will_save_change_to_account_id?

  # Entered in percent. A blank growth rate is the plan's; a blank fee or
  # penalty is none. Input that is no number is refused, not read as zero.
  %i[growth_rate fee_rate penalty_rate].each do |attribute|
    define_method(:"#{attribute}_percent") do
      percent_inputs.fetch(attribute) { public_send(attribute)&.*(100) }
    end

    define_method(:"#{attribute}_percent=") do |percent|
      parsed = BigDecimal(percent.to_s.strip, exception: false)
      parsed || percent.blank? ? percent_inputs.delete(attribute) : percent_inputs[attribute] = percent
      public_send(:"#{attribute}=", parsed ? parsed / 100 : (0 unless attribute == :growth_rate))
    end
  end

  def aged?
    access.in?(AGED_ACCESSES)
  end

  # Whether it says nothing an account without one would not.
  def default?
    growth_rate.nil? && fee_rate.zero? && access == "open"
  end

  # Takes the settings suggested for its account, going by what that is.
  def suggest(inflation_rate:)
    suggestion = RetirementPlan::AccountSuggestion.new(account)
    self.growth_rate = suggestion.growth_rate(inflation_rate: inflation_rate)
    self.access_age = suggestion.access_age
    self.access = access_age ? "penalty" : "open"
    self.penalty_rate = suggestion.penalty_rate
    self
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
      return if retirement_plan.homes.exists?(id: account.id) && fee_rate.zero? && access == "open"

      errors.add(:account, :invalid)
    end
end
