# The property in a plan: what each one grows by, and the costs that follow it.
module RetirementPlan::Homes
  extend ActiveSupport::Concern

  # Property someone can own and still pay rent for their home.
  NOT_A_HOME = %w[investment_property second_home plot commercial agri_land].freeze

  # The property among the user's accounts.
  def homes
    finance_accounts.where(accountable_type: "Property").includes(:accountable)
  end

  # The homes the user lives in, the most valuable first.
  def own_homes
    homes.reject { |account| account.subtype.in?(NOT_A_HOME) }.sort_by { |account| -account.balance }
  end

  # What a property grows by before inflation: its own rate, else the one for
  # all property. Nil without either, when it keeps up with inflation.
  def home_growth_rate(account_id)
    home_growth_rates.fetch(account_id, property_growth_rate)
  end

  # The rates of the properties that have their own, by account id.
  def home_growth_rates
    @home_growth_rates ||= account_settings.includes(:account).select { |setting| setting.account.property? && setting.growth_rate }
      .to_h { |setting| [ setting.account_id, setting.growth_rate ] }
  end

  # Has the plan go by a rate for a property without saving it; nil for the one
  # it usually has.
  def assume_home_growth(account_id, rate)
    @home_growth_rates = home_growth_rates.except(account_id).merge({ account_id => rate }.compact)
  end

  # The same against inflation, as a stream's growth is.
  def home_growth_over_inflation(account_id)
    rate = home_growth_rate(account_id)
    rate ? rate - inflation_rate : BigDecimal("0")
  end

  def reload(...)
    @home_growth_rates = nil
    super
  end

  # Homes with none of their costs in the plan yet.
  def homes_without_costs
    counted = streams.select(&:home_cost).map(&:account_id)
    own_homes.reject { |account| account.id.in?(counted) }
  end

  # A month of the tax and insurance the user pays through their mortgage, as
  # far as their transactions show it: loan payments beyond what the loans ask.
  def costs_through_mortgage(as_of:, usual:)
    currency = user.family.currency
    repayments = loan_lines(as_of: as_of)
    return {} if repayments.empty? || repayments.any? { |line| line[:currency] != currency }

    paid = annual_expenses(as_of) - annual_living_costs(as_of)
    RetirementPlan::HomeCosts.through_mortgage(paid: paid / 12, repayment: repayments.sum { |line| line[:annual_amount] } / 12, usual: usual)
  end

  private
    # The home costs a plan on tracked spending has beside it, a year. Their
    # living costs leave out loan payments, and with them tax and insurance
    # paid that way.
    def annual_home_costs(as_of)
      streams.select { |stream| stream.home_cost && stream.kind == "expense" }.sum(BigDecimal("0")) do |stream|
        Money.new(stream.current_annual_amount, stream.currency).exchange_to(user.family.currency, date: as_of).amount
      rescue Money::ConversionError
        0
      end
    end
end
