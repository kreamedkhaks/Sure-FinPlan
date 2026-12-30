# A plan's years, account by account. A RetirementPlan::Simulation that works on
# these accounts has them on record. One that works on a single pot says only
# what goes in and comes out each year, and a RetirementPlan::AccountPool then
# says where from and what is left.
#
# Pure, as both are.
class RetirementPlan::AccountProjection
  # `accounts` is the year as the pool worked it out, by account id.
  # `growth` is what the year's growth adds up to before `fees`.
  Row = Data.define(:year, :age, :start_value, :contribution, :withdrawal, :growth, :fees, :penalty, :end_value, :end_value_real, :accounts)

  attr_reader :simulation, :pool

  # @param balances [Hash] what each account holds on the reference date, by id
  def initialize(simulation:, pool:, balances:)
    raise ArgumentError, "each account needs a balance" unless pool.pots.map(&:id).sort == balances.keys.sort

    @simulation = simulation
    @pool = pool
    @opening = balances.transform_values(&:to_d)
  end

  def rows
    @rows ||= build_rows
  end

  # What an account holds at a row's end, in money of the reference date.
  def real_balance(row, account_id)
    row.accounts.balances.fetch(account_id) / simulation.inflation_to_end_of(row.year)
  end

  def survives?
    depletion_year.nil?
  end

  # The first year with a withdrawal that the accounts within reach cannot
  # meet. Others may still hold money: see #locked_at_depletion.
  def depletion_year
    depletion_row&.year
  end

  # What was out of reach, in locked accounts, when the money ran out.
  def locked_at_depletion
    depletion_row ? depletion_row.accounts.locked : 0
  end

  private
    def depletion_row
      return @depletion_row if defined?(@depletion_row)

      @depletion_row = rows.find { |row| row.accounts.shortfall.positive? }
    end

    def build_rows
      return recorded_rows if simulation.accounts&.pool.equal?(pool)

      balances = @opening
      first_year = simulation.first_year

      simulation.yearly_flows.each_with_index.map do |(contribution, withdrawal), n|
        year = first_year + n
        start_value = balances.values.sum
        accounts = pool.advance(balances, year: year, withdrawal: withdrawal, savings: contribution - simulation.workplace_savings.fetch(n),
                                        retirement_savings: simulation.workplace_savings.fetch(n), fraction: n.zero? ? simulation.first_year_fraction : 1)
        balances = accounts.balances
        row(year, start_value: start_value, contribution: contribution, withdrawal: withdrawal, accounts: accounts)
      end
    end

    def recorded_rows
      simulation.records.map do |record|
        row(record.year, start_value: record.opening.values.sum, contribution: record.contribution, withdrawal: record.withdrawal, accounts: record.accounts)
      end
    end

    def row(year, start_value:, contribution:, withdrawal:, accounts:)
      Row.new(
        year: year, age: year - simulation.birth_year, start_value: start_value, contribution: contribution, withdrawal: withdrawal,
        growth: accounts.growth.values.sum, fees: accounts.fees.values.sum, penalty: accounts.penalty,
        end_value: accounts.total, end_value_real: accounts.total / simulation.inflation_to_end_of(year), accounts: accounts
      )
    end
end
