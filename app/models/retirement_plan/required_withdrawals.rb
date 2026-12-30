# What the United States has people take out of their pre-tax retirement accounts
# each year once they are old enough: a share of what an account held at the end
# of the year before, which grows with age.
#
# Goes by the Uniform Lifetime Table, which nearly everyone uses. One spouse more
# than ten years younger lowers the share, which is left out, as is waiting until
# retirement with a current employer's plan.
module RetirementPlan::RequiredWithdrawals
  # Someone born in 1959 is taken to start at 73, as the regulations proposed in
  # 2024 have it: the law reads both ways.
  EARLIER_AGE = 73
  LATER_AGE = 75
  LATER_FROM_BIRTH_YEAR = 1960

  SUBTYPES = %w[401k 403b 457b tsp ira sep_ira simple_ira].freeze

  # Treas. Reg. 1.401(a)(9)-9(c), from 2022: the years to divide by, from 73 on.
  # The last stands for every later age.
  DIVISORS = %w[26.5 25.5 24.6 23.7 22.9 22.0 21.1 20.2 19.4 18.5 17.7 16.8 16.0 15.2 14.4 13.7 12.9 12.2 11.5 10.8 10.1 9.5 8.9 8.4 7.8 7.3 6.8 6.4
                6.0 5.6 5.2 4.9 4.6 4.3 4.1 3.9 3.7 3.5 3.4 3.3 3.1 3.0 2.9 2.8 2.7 2.5 2.3 2.0].map(&:to_d).freeze

  def self.start_age(birth_year)
    birth_year >= LATER_FROM_BIRTH_YEAR ? LATER_AGE : EARLIER_AGE
  end

  # What an account's balance is divided by to give what comes out in a year, by
  # its owner's year of birth. Nil before it has to.
  def self.divisor(birth_year, year)
    age = year - birth_year
    return if age < start_age(birth_year)

    DIVISORS.fetch(age - EARLIER_AGE, DIVISORS.last)
  end
end
