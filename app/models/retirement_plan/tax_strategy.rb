# How a plan uses the years it pays little tax: a federal bracket to stay
# within, and what is done up to the top of it.
#
#   convert  moves pre-tax money to a Roth, paying the tax on it now
#   shield   stops taking pre-tax money out there, and lives on tax-free money
#            first. Pre-tax money still pays when nothing else is left.
#
# `bracket` is its rate in percent. Conversions run over the years from
# `from_year` to `until_year`, nil for no end, up to `yearly_cap`, nil for none,
# in the money of `base_year`.
#
# `subsidy_limit` and `surcharge_tier` are lower tops for the years that health
# insurance depends on: see RetirementPlan::HealthCosts#room. Nil for neither. `gains_limit` keeps
# investment gains in their 0% bracket.
RetirementPlan::TaxStrategy = Data.define(:bracket, :convert, :shield, :from_year, :until_year, :yearly_cap, :base_year, :inflation_rate, :subsidy_limit, :surcharge_tier, :gains_limit) do
  def initialize(bracket:, convert: false, shield: false, from_year: nil, until_year: nil, yearly_cap: nil, base_year: nil, inflation_rate: 0, subsidy_limit: nil, surcharge_tier: nil, gains_limit: false)
    super
  end

  def converts_in?(year)
    convert && (from_year.nil? || year >= from_year) && (until_year.nil? || year <= until_year)
  end

  # Nil without one.
  def cap_in(year)
    yearly_cap && yearly_cap.to_f * (1 + inflation_rate.to_f)**(year - base_year)
  end
end
