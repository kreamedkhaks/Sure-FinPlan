# Where a plan's household pays tax, for a plan that works tax out from the U.S.
# brackets each year instead of taking a rate off each income.
module RetirementPlan::BracketTaxes
  extend ActiveSupport::Concern

  # How old to take the user to be when the plan doesn't say; age moves only
  # what is left out for older people.
  ASSUMED_AGE = 40
  # The part of an investment account not known to be gain. What was paid for
  # it isn't always recorded, so half its balance is taken to be cost.
  ASSUMED_BASIS = BigDecimal("0.5")

  included do
    normalizes :tax_state, :tax_place, with: ->(value) { value.presence }
    before_validation :drop_tax_place_elsewhere

    validates :tax_state, inclusion: { in: ->(_) { RetirementPlan::Taxes::Tables.states.map(&:last) } }, allow_nil: true
    validates :tax_local_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }, allow_nil: true
  end

  def tax_local_rate_percent
    tax_local_rate && tax_local_rate * 100
  end

  def tax_local_rate_percent=(percent)
    self.tax_local_rate = BigDecimal(percent.to_s.strip, exception: false)&./(100)
  end

  # The tables are in dollars.
  def bracket_taxes?
    tax_by_bracket? && user&.family&.currency == "USD"
  end

  # Nil while the plan's incomes carry their own rates.
  def taxes(as_of:)
    return unless bracket_taxes?

    @taxes ||= {}
    key = [ as_of, tax_birth_years(as_of), inflation_rate, tax_state, tax_joint, tax_place, tax_local_rate ]
    @taxes[key] ||= RetirementPlan::Taxes.new(birth_years: tax_birth_years(as_of), inflation_rate: inflation_rate, state: tax_state,
                                              joint: tax_joint, place: tax_place, local_rate: tax_local_rate)
  end

  private
    # Everyone with an income of their own, and a partner taxed with the user.
    def tax_birth_years(as_of)
      yours = birth_year || as_of.year - ASSUMED_AGE
      partner = partner_birth_year || (yours if tax_joint? || streams.any? { |stream| stream.income? && stream.earner == "partner" })
      [ yours, partner ].compact
    end

    # Of this year's income, given as RetirementPlan::Taxes.income takes it.
    def tax_on(received, as_of:)
      received.any? ? taxes(as_of: as_of).bill(as_of.year, RetirementPlan::Taxes.income(received)).total : 0
    end

    def drop_tax_place_elsewhere
      self.tax_place = nil unless RetirementPlan::Taxes::Tables.place?(tax_state, tax_place)
      self.tax_local_rate = nil unless RetirementPlan::Taxes::Tables.elsewhere?(tax_place)
    end

    # How taking money out of an account is taxed, for a
    # RetirementPlan::AccountPool::Pot. Cash has no gain.
    def tax_terms(account)
      case account.tax_treatment
      when :tax_deferred then { tax: :deferred }
      when :tax_exempt, :tax_advantaged then { tax: :free }
      else { tax: :taxable, basis_share: account.accountable_type == "Depository" ? 1 : ASSUMED_BASIS }
      end
    end
end
