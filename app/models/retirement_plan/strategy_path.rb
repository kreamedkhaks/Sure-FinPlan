# A plan's path as a tax strategy is judged by it, year by year in today's
# money: the tax paid, what the estate would keep if the plan ended then, and
# the net worth. Each is a Hash by year.
class RetirementPlan::StrategyPath
  # Differences in tax below this are rounding.
  NOTABLE = 100

  # Extra tax paid up to the end of `year`, and what is saved after it.
  Payback = Data.define(:year, :age, :extra, :saved)

  attr_reader :simulation

  # Nil for a path without tax by the brackets, or without accounts.
  def self.of(simulation:, net_worth:, terms:)
    new(simulation: simulation, net_worth: net_worth, terms: terms) if simulation&.untaxed_by_year
  end

  # @param net_worth [RetirementPlan::NetWorth] what is owned and owed beside
  #   the savings, which come from the simulation
  def initialize(simulation:, net_worth:, terms:)
    @simulation = simulation
    @beside = net_worth.rows.index_by(&:year)
    @terms = terms
  end

  def taxes
    @taxes ||= by_year { |row| simulation.taxes_in(row.year).total }
  end

  def estate
    @estate ||= estates.transform_values(&:net)
  end

  def net_worth
    @net_worth ||= estates.transform_values { |estate| estate.gross - estate.debts }
  end

  # What the heirs owe on what is left when the plan ends.
  def heirs_tax
    left = estates.values.last
    left.heirs_income_tax + left.heirs_gains_tax
  end

  # How much less of it than on another path; nil unless it is less.
  def heirs_saving_against(other)
    (other.heirs_tax - heirs_tax).then { |saving| saving if saving > NOTABLE }
  end

  # How tax paid early compares with tax saved later, against another path. Nil
  # unless there is some of both.
  def payback_against(other)
    ahead = 0
    running = taxes.map { |year, amount| [ year, ahead += amount - other.taxes.fetch(year, 0) ] }
    year, extra = running.max_by(&:last)
    saved = extra - running.last.last
    Payback.new(year: year, age: year - simulation.birth_year, extra: extra, saved: saved) if extra > NOTABLE && saved > NOTABLE
  end

  # Over the whole plan, in today's money. The rate is a fraction.
  def average_rate
    simulation.average_tax_rate
  end

  def total_tax
    simulation.lifetime_taxes
  end

  def total_converted
    converted.values.sum
  end

  # What has to come out of pre-tax accounts, spent or not.
  def required
    simulation.lifetime_by_account { |record| record.accounts.required }.values.sum
  end

  def penalties
    simulation.lifetime_penalties
  end

  # What income adds to Medicare, and what it takes off marketplace insurance.
  # Nil without insurance that goes by it.
  def surcharges
    health_total(:surcharge)
  end

  def subsidies
    health_total(:subsidy)
  end

  # What comes out of each account over the plan, and what of it moves to a Roth,
  # by the accounts' ids.
  def withdrawn
    @withdrawn ||= simulation.lifetime_by_account { |record| record.accounts.withdrawals }
  end

  def converted
    @converted ||= simulation.lifetime_by_account(&:converted)
  end

  # The years in which pre-tax money comes out past the strategy's limit.
  def years_over_limit
    simulation.records.select(&:over_limit).map(&:year)
  end

  private
    def health_total(part)
      simulation.rows.sum { |row| simulation.taxes_in(row.year).public_send(part) } if simulation.lifetime_health
    end

    def by_year
      simulation.rows.to_h { |row| [ row.year, yield(row) ] }
    end

    def estates
      @estates ||= begin
        untaxed = simulation.untaxed_by_year
        by_year do |row|
          beside = @beside.fetch(row.year)
          held = untaxed.fetch(row.year)
          RetirementPlan::Estate.new(terms: @terms, savings: row.end_value_real, untaxed: held.fetch(:income), gain: held.fetch(:gain),
                                     property: beside.property, other: beside.vehicles + beside.other, debts: beside.debts)
        end
      end
    end
end
