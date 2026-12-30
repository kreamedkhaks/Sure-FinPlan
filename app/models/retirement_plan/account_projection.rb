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

  # What each year took from each type of money, by year, in money of the
  # reference date: see RetirementPlan::AccountPool::SOURCES. What has to come
  # out is in it, and the penalties are.
  def drawn_by_source
    paid_in = simulation.accounts&.paid_in || {}
    rows.to_h do |row|
      drawn = Hash.new(0)
      row.accounts.withdrawals.each do |id, amount|
        pot = pots_by_id.fetch(id)
        first = pot.layered_in?(row.year) ? [ amount, paid_in.fetch(id, 0) ].min : 0
        drawn[:roth_paid_in] += first
        drawn[pot.source] += amount - first
      end
      paid_in = row.accounts.paid_in
      [ row.year, drawn.select { |_, amount| amount.positive? }.transform_values { |amount| amount / simulation.inflation_to_end_of(row.year) } ]
    end
  end

  # What the accounts of these RetirementPlan::AccountPool::SOURCES hold when
  # the plan ends, in today's money.
  def held_at_end(sources)
    last = rows.last
    held = pool.pots.select { |pot| pot.source.in?(sources) }.sum(BigDecimal("0")) { |pot| last.accounts.balances.fetch(pot.id) }
    held / simulation.inflation_to_end_of(last.year)
  end

  # What an account holds at the end of a month, in money of the reference date.
  def real_balance_in(year, month, account_id)
    balances = (@month_ends ||= {})[year] ||= month_ends(year)
    (balances.fetch(month).fetch(account_id) / simulation.inflation_to_end_of(year, month)).round(10)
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
    # On the terms the year was recorded with. What is converted moves as the
    # year ends, so December is the record's own.
    def month_ends(year)
      n = year - simulation.first_year
      opening = n.zero? ? @opening : rows.fetch(n - 1).accounts.balances
      record = simulation.records.fetch(n) if simulation.accounts
      terms = record ? { paid_in: record.paid_in, allowance: record.allowance } : {}
      ends = simulation.by_month(year) { |months, ended| pool.advance(opening, year: year, stretches: months, **terms) { |held| ended << held } }
      ends.merge(12 => rows.fetch(n).accounts.balances)
    end

    def pots_by_id
      @pots_by_id ||= pool.pots.index_by(&:id)
    end

    def depletion_row
      return @depletion_row if defined?(@depletion_row)

      @depletion_row = rows.find { |row| row.accounts.shortfall.positive? }
    end

    def build_rows
      return recorded_rows if simulation.accounts&.pool.equal?(pool)

      balances = @opening
      first_year = simulation.first_year

      simulation.stretches.each_with_index.map do |stretches, n|
        contribution, withdrawal = simulation.yearly_flows.fetch(n)
        year = first_year + n
        start_value = balances.values.sum
        accounts = pool.advance(balances, year: year, stretches: stretches)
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
