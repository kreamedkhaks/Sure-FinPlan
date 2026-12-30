# How an account that funds a plan is treated, going by what it is: which kind
# of money it holds, whose it is, the rules on using it early and the growth
# suggested for it.
#
# A plan goes by the rules unless its user says otherwise. The growth is only
# offered. Access ages and penalties are the United States' rules, so accounts
# of other countries get none.
class RetirementPlan::AccountSuggestion
  # The first whole year after 59 and a half, as a plan works in whole years.
  RETIREMENT_ACCESS_AGE = 60
  RETIREMENT_PENALTY = BigDecimal("0.10")
  HSA_ACCESS_AGE = 65
  HSA_PENALTY = BigDecimal("0.20")

  DIVIDEND_RATE = BigDecimal("0.015")
  # Plans that open once their owner has left the employer, without a penalty.
  PENALTY_FREE = %w[457b].freeze

  # When an account's money can be used: one of AccountSetting::ACCESSES but
  # "usual", with the age and the penalty where it has them.
  Access = Data.define(:kind, :age, :penalty_rate)

  def initialize(account)
    @account = account
  end

  # One of RetirementPlan::AccountPool::KINDS. A health savings account is
  # retirement money wherever it is held.
  def kind
    return :retirement if hsa? || retirement?

    { "Depository" => :cash, "Crypto" => :crypto }.fetch(@account.accountable_type, :taxable)
  end

  # Which of RetirementPlan::AccountPool::SOURCES its money is.
  def source
    return kind unless kind == :retirement
    return :health if hsa?

    @account.tax_treatment == :tax_exempt ? :tax_free : :pretax
  end

  # Cash holds steady while the markets move.
  def steady?
    @account.accountable_type == "Depository"
  end

  # Cash is suggested to keep up with prices, no more. Nil is the plan's rate.
  def growth_rate(inflation_rate:)
    inflation_rate if steady?
  end

  def access
    Access.new(kind: access_age ? "penalty" : "open", age: access_age, penalty_rate: penalty_rate)
  end

  def access_age
    return HSA_ACCESS_AGE if hsa?

    RETIREMENT_ACCESS_AGE if early_penalty?
  end

  def penalty_rate
    return HSA_PENALTY if hsa?

    early_penalty? ? RETIREMENT_PENALTY : BigDecimal("0")
  end

  def hsa?
    @account.subtype == "hsa"
  end

  # A Roth: what was paid in can come out at any time, and its growth has to
  # wait.
  def layered?
    us_retirement? && @account.tax_treatment == :tax_exempt
  end

  # Whether some of it has to come out each year from an age.
  def required_withdrawals?
    RetirementPlan::RequiredWithdrawals::SUBTYPES.include?(@account.subtype)
  end

  # The part of an investment account taken to be paid out as dividends a year,
  # about what a fund of the whole stock market pays over the long run.
  def dividend_rate
    @account.accountable_type == "Investment" && kind == :taxable && !@account.tax_advantaged? ? DIVIDEND_RATE : BigDecimal("0")
  end

  # An account of another member of the family is the partner's. A retirement
  # account has one owner, and any other may be shared.
  def owner(user:)
    return :partner if @account.owner_id && @account.owner_id != user.id

    kind == :retirement ? :you : :both
  end

  private
    def early_penalty?
      us_retirement? && PENALTY_FREE.exclude?(@account.subtype)
    end

    def retirement?
      @account.tax_treatment.in?(%i[tax_deferred tax_exempt])
    end

    def us_retirement?
      retirement? && Investment::SUBTYPES.dig(@account.subtype, :region) == "us"
    end
end
