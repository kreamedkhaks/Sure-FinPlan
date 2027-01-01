# The whole net worth along a plan's path, year by year in today's money: the
# savings the simulation projects, plus everything else the user counts in
# their finances.
#
# Pure, like RetirementPlan::Simulation: the accounts come in as
# RetirementPlan::AccountRoles groups, already converted.
#
# What the plan does not fund from follows one rule for each type:
#   property               grows at its own rate in `own_rates`, by account id,
#                          else at `property_rate`, both before inflation, or
#                          keeps up with inflation without either
#   vehicles               lose VEHICLE_DEPRECIATION of it a year
#   loans the plan repays  follow their projected payoff
#   everything else        stays at today's amount after inflation, cards the
#                          user pays and runs up again among them
#
# A loan the plan has no repayments for stays owed in full: paying it down
# would credit the plan with payments its spending does not include.
class RetirementPlan::NetWorth
  VEHICLE_DEPRECIATION = BigDecimal("0.15")

  # `debts` is what is owed, as a positive figure.
  Row = Data.define(:year, :age, :savings, :property, :vehicles, :other, :debts) do
    def total
      savings + property + vehicles + other - debts
    end
  end

  attr_reader :property_rate, :own_rates

  def initialize(simulation:, groups:, property_rate: nil, own_rates: {}, purchases: [])
    @purchases = purchases
    @simulation = simulation
    @property_rate = property_rate
    @accounts = groups.flat_map(&:rows)
    @own_rates = own_rates.slice(*properties.map { |row| row.account.id })
  end

  # Where the plan starts: the reference date's balances, which add up to the
  # net worth the rest of the app shows.
  def today
    @today ||= Row.new(
      year: simulation.first_year, age: simulation.first_year - simulation.birth_year,
      savings: total_of(funding), property: total_of(properties), vehicles: total_of(vehicles),
      other: total_of(others), debts: total_of(debts)
    )
  end

  # Each year's end.
  def rows
    @rows ||= simulation.rows.map do |row|
      years = simulation.first_year_fraction + (row.year - simulation.first_year)

      homes, cars, loans, other = purchased_in(row.year, 12, years)
      Row.new(
        year: row.year, age: row.age, savings: row.end_value_real,
        property: homes + property_after(years), vehicles: cars + today.vehicles * compound(1 - VEHICLE_DEPRECIATION, years),
        other: today.other + other, debts: loans + total_of(steady_debts) + repaid_debts_in(row.year, years)
      )
    end
  end

  # What is held outside the savings and what is owed, at the end of a month.
  def beside_savings_in(year, month)
    years = simulation.first_year_fraction + (year - simulation.first_year) - BigDecimal(12 - month) / 12
    homes, cars, loans, other = purchased_in(year, month, years)
    debts = loans + total_of(steady_debts) + repaid_debts_in(year, years, month)
    [ homes + cars + other + property_after(years) + today.vehicles * compound(1 - VEHICLE_DEPRECIATION, years) + today.other - debts, debts ]
  end

  def at_retirement
    rows.find { |row| row.year == simulation.retirement_year }
  end

  def at_end
    rows.last
  end

  # The loans the plan repays that still have a balance at its end, most often
  # because the contract's repayments no longer clear them.
  def loans_left_owing
    repaid_debts.map(&:account).select { |account| account.converted_balance.positive? && share_left(account, simulation.last_year).positive? }
  end

  private
    attr_reader :simulation, :accounts

    def purchased_in(year, month, years)
      return [ 0, 0, 0, 0 ] if @purchases.empty?

      date = Date.new(year, month, 1)
      prices = compound(1 + simulation.inflation_rate, years)
      homes = cars = loans = other = 0.to_d
      @purchases.each do |purchase|
        next unless purchase.held_at?(date)

        elapsed = purchase.elapsed_at(date) + 1
        value = purchase.value(elapsed)
        if purchase.kind == "home"
          homes += value
        elsif purchase.kind == "other"
          other += value
        else
          cars += value
        end
        loans += purchase.balance(elapsed)
      end
      [ homes / prices, cars / prices, loans / prices, other / prices ]
    end

    def funding
      accounts.select { |row| row.role == :funds }
    end

    def debts
      accounts.select { |row| row.account.classification == "liability" }
    end

    def repaid_debts
      debts.select { |row| row.role == :repayments }
    end

    def steady_debts
      debts - repaid_debts
    end

    # In today's money.
    def property_after(years)
      value_by_rate.sum(BigDecimal("0")) do |rate, value|
        value * (rate ? compound((1 + rate) / (1 + simulation.inflation_rate), years) : 1)
      end
    end

    def value_by_rate
      @value_by_rate ||= properties.group_by { |row| own_rates.fetch(row.account.id, property_rate) }.transform_values { |rows| total_of(rows) }
    end

    def properties
      accounts.select { |row| row.account.accountable_type == "Property" }
    end

    def vehicles
      accounts.select { |row| row.account.accountable_type == "Vehicle" }
    end

    def others
      accounts - funding - debts - properties - vehicles
    end

    def total_of(rows)
      rows.sum(BigDecimal("0")) { |row| row.account.converted_balance }
    end

    # A loan's balance is fixed in the money of its day, so inflation shrinks
    # it in today's.
    def repaid_debts_in(year, years, month = 12)
      owed = repaid_debts.sum(BigDecimal("0")) { |row| row.account.converted_balance * share_left(row.account, year, month) }
      owed / compound(1 + simulation.inflation_rate, years)
    end

    # The part of today's loan balance still owed at a month's end. A share, so
    # it holds in the family's currency whatever the loan's own is.
    def share_left(account, year, month = 12)
      ended = Date.new(year, month, -1)
      payment = payments_for(account).reverse_each.find { |row| row[:payment_date] <= ended }
      payment ? payment[:ending_balance] / account.balance : 1
    end

    def payments_for(account)
      @payments ||= {}
      @payments[account.id] ||= Loan::PayoffProjection.new(account.accountable, as_of: simulation.as_of).payments
    end

    # BigDecimal#** is exact for whole exponents only.
    def compound(factor, years)
      years.frac.zero? ? factor**years.to_i : factor.power(years, 20)
    end
end
