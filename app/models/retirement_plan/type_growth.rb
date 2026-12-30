# A plan's growth rates by type of account, before inflation. An account with a
# rate of its own keeps that, and a type without one grows at the plan's rate.
#
# Brokerage accounts are the plan's rate, `expected_annual_return`, so only the
# other types are stored.
module RetirementPlan::TypeGrowth
  extend ActiveSupport::Concern

  TYPES = %w[brokerage retirement savings cash crypto property].freeze
  STORED = (TYPES - %w[brokerage]).freeze
  # What people hold for years at a bank, rather than spend from.
  SAVINGS_SUBTYPES = %w[savings cd money_market].freeze
  SHELTERED = %i[tax_deferred tax_exempt tax_advantaged].freeze

  # One of TYPES, or nil for an account that has no growth rate by type.
  def self.type_of(account)
    case account.accountable_type
    when "Depository" then account.subtype.in?(SAVINGS_SUBTYPES) ? "savings" : "cash"
    when "Investment" then account.tax_treatment.in?(SHELTERED) ? "retirement" : "brokerage"
    when "Crypto" then "crypto"
    when "Property" then "property"
    end
  end

  included do
    STORED.each do |type|
      define_method(:"#{type}_growth_rate") { growth_rates[type]&.to_d }
      define_method(:"#{type}_growth_rate=") do |rate|
        self.growth_rates = rate.nil? ? growth_rates.except(type) : growth_rates.merge(type => rate.to_d.to_s("F"))
      end
    end

    validates(*STORED.map { |type| :"#{type}_growth_rate" }, numericality: { greater_than: -1, less_than_or_equal_to: 1 }, allow_nil: true)
  end

  # The rate set for the account's type; nil when there is none.
  def type_growth_rate(account)
    growth_rates[RetirementPlan::TypeGrowth.type_of(account)]&.to_d
  end

  # What an account grows by unless it has a rate of its own.
  def usual_growth_rate(account)
    type_growth_rate(account) || expected_annual_return
  end

  def growth_by_type?
    growth_rates.any?
  end
end
