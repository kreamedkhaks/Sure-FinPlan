# Where a plan's household pays tax, for a plan that works tax out from the U.S.
# brackets each year instead of taking a rate off each income.
module RetirementPlan::BracketTaxes
  extend ActiveSupport::Concern

  # How old to take the user to be when the plan doesn't say; age moves only
  # what is left out for older people.
  ASSUMED_AGE = 40

  included do
    include RetirementPlan::TaxHome

    validates :insurance_household_size, numericality: { only_integer: true, in: 1..20 }, allow_nil: true
  end

  # The tables are in dollars.
  def bracket_taxes?
    tax_by_bracket? && user&.family&.currency == "USD"
  end

  # Nil while the plan's incomes carry their own rates.
  def taxes(as_of:)
    return unless bracket_taxes?

    @taxes ||= {}
    key = [ as_of, tax_birth_years(as_of), inflation_rate, tax_residence, tax_joint, tax_moves ]
    @taxes[key] ||= RetirementPlan::Taxes.new(birth_years: tax_birth_years(as_of), inflation_rate: inflation_rate, joint: tax_joint, **tax_residence.to_h, moves: tax_moves)
  end

  # Where its milestones take the household, by their ids.
  def tax_moves
    active_milestones.select(&:moves?).to_h { |milestone| [ milestone.id, milestone.tax_residence ] }
  end

  # What income changes about health insurance. Nil as #taxes is.
  def health_costs(as_of:)
    return unless bracket_taxes?

    RetirementPlan::HealthCosts.new(taxes: taxes(as_of: as_of), inflation_rate: inflation_rate, household_size: insurance_household_size)
  end

  # Whether any of its lines is insurance whose price goes by income: any at
  # all, or of one kind.
  def health_coverage?(kind = nil)
    bracket_taxes? && streams.any? { |stream| kind ? stream.coverage == kind : stream.coverage }
  end

  # Whether the plan is for two.
  def partner?
    partner_birth_year.present? || partner_name.present? || tax_joint? || streams.any? { |stream| stream.income? && stream.earner == "partner" }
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

    # How taking money out of an account is taxed, for a
    # RetirementPlan::AccountPool::Pot. Cash has no gain. A plan's spending
    # isn't told apart into medical costs, so health savings are taxed as when
    # they pay for something else.
    def tax_terms(setting, owner)
      suggestion = setting.suggestion
      return { tax: :deferred } if suggestion.hsa?

      case setting.account.tax_treatment
      when :tax_deferred then { tax: :deferred, required_born: (birth_year_of(owner) if suggestion.required_withdrawals?) }
      when :tax_exempt, :tax_advantaged then { tax: :free }
      else { tax: :taxable, **yearly_income(setting) }
      end
    end

    # All cash grows by is interest. Of an investment's growth, only dividends are
    # taxed before it is sold.
    def yearly_income(setting)
      if setting.account.accountable_type == "Depository"
        { basis_share: 1, interest_rate: [ setting.growth_rate || usual_growth_rate(setting.account), BigDecimal("0") ].max }
      else
        { basis_share: paid_in_share(setting), dividend_rate: setting.dividend_rate || setting.suggestion.dividend_rate }
      end
    end
end
