# How an account that funds a plan is treated, going by what it is: which kind
# of money it holds, and the settings suggested for it. Suggestions are only
# offered; a plan uses the ones its user takes.
#
# Access ages and penalties are the United States' rules, so accounts of other
# countries get none.
class RetirementPlan::AccountSuggestion
  # The first whole year after 59 and a half, as a plan works in whole years.
  RETIREMENT_ACCESS_AGE = 60
  RETIREMENT_PENALTY = BigDecimal("0.10")
  HSA_ACCESS_AGE = 65
  HSA_PENALTY = BigDecimal("0.20")

  def initialize(account)
    @account = account
  end

  # One of RetirementPlan::AccountPool::KINDS. A health savings account is
  # retirement money wherever it is held.
  def kind
    return :retirement if hsa? || retirement?

    { "Depository" => :cash, "Crypto" => :crypto }.fetch(@account.accountable_type, :taxable)
  end

  # Cash holds steady while the markets move.
  def steady?
    @account.accountable_type == "Depository"
  end

  # Cash is suggested to keep up with prices, no more. Nil is the plan's rate.
  def growth_rate(inflation_rate:)
    inflation_rate if steady?
  end

  def access_age
    return HSA_ACCESS_AGE if hsa?

    RETIREMENT_ACCESS_AGE if us_retirement?
  end

  def penalty_rate
    return HSA_PENALTY if hsa?

    us_retirement? ? RETIREMENT_PENALTY : BigDecimal("0")
  end

  private
    def hsa?
      @account.subtype == "hsa"
    end

    def retirement?
      @account.tax_treatment.in?(%i[tax_deferred tax_exempt])
    end

    def us_retirement?
      retirement? && Investment::SUBTYPES.dig(@account.subtype, :region) == "us"
    end
end
