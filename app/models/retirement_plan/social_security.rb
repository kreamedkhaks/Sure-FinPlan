# A rough U.S. Social Security retirement benefit, as if today's pay were what
# someone earned, in today's money, over a whole career. For a starting figure
# a user can replace with their own statement's.
module RetirementPlan::SocialSecurity
  # The Social Security Administration's figures for 2027: the monthly bend
  # points of the benefit formula, the most pay it counts, and the average
  # retired worker's benefit.
  YEAR = 2027
  FIRST_BEND = 1_340
  SECOND_BEND = 8_077
  PAY_LIMIT = 192_300
  AVERAGE_BENEFIT = 2_170

  # For anyone born in 1960 or later.
  FULL_AGE = 67
  CLAIM_AGES = (62..70)

  module_function

  # A month, claimed at the full retirement age.
  def full_benefit(annual_pay)
    monthly = [ annual_pay, PAY_LIMIT ].min / BigDecimal(12)

    [ monthly, FIRST_BEND ].min * BigDecimal("0.9") +
      ([ monthly, SECOND_BEND ].min - FIRST_BEND).clamp(0..) * BigDecimal("0.32") +
      (monthly - SECOND_BEND).clamp(0..) * BigDecimal("0.15")
  end

  # The share of the full benefit paid when claimed at `age`: 5/9 of a percent
  # less for each of the first 36 months early and 5/12 for each before those,
  # 2/3 more for each month late.
  def share_at(age)
    months = (age.clamp(CLAIM_AGES) - FULL_AGE) * 12
    percent = if months.negative?
      -([ -months, 36 ].min * Rational(5, 9) + (-months - 36).clamp(0..) * Rational(5, 12))
    else
      months * Rational(2, 3)
    end

    (1 + percent / 100).to_d(10)
  end
end
