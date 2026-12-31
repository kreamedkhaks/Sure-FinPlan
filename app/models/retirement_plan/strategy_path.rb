# A plan's path as a tax strategy is judged by it, year by year in today's
# money: the tax paid, what the estate would keep if the plan ended then, and
# the rest of METRICS. Each is a Hash by year.
class RetirementPlan::StrategyPath
  # What a metric's years come to over the plan: their sum for a :flow, the last
  # for a :stock, and for a :rate the whole plan's. `wanted` is whether :more or
  # :less of it is better, nil where that depends.
  Metric = Data.define(:kind, :wanted)
  METRICS = {
    "taxes" => Metric.new(:flow, :less), "effective_rate" => Metric.new(:rate, :less), "net_worth" => Metric.new(:stock, :more), "net_legacy" => Metric.new(:stock, :more),
    "taxable_income" => Metric.new(:flow, nil), "withdrawals" => Metric.new(:flow, nil), "required" => Metric.new(:flow, :less), "surcharges" => Metric.new(:flow, :less),
    "conversions" => Metric.new(:flow, nil), "harvesting" => Metric.new(:flow, nil), "shielding" => Metric.new(:flow, nil)
  }.freeze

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
    @taxes ||= each_year { |row| simulation.taxes_in(row.year).total }
  end

  def estate
    @estate ||= estates.transform_values(&:net)
  end

  def net_worth
    @net_worth ||= estates.transform_values { |estate| estate.gross - estate.debts }
  end

  # A metric's amount by year.
  def by_year(metric)
    (@metrics ||= {})[metric] ||= case metric
    when "taxes" then taxes
    when "net_worth" then net_worth
    when "net_legacy" then estate
    when "effective_rate" then taxes.to_h { |year, tax| [ year, share(tax, taxed.fetch(year).fetch(:total)) ] }
    when "taxable_income" then taxed.transform_values { |income| income.fetch(:taxable) }
    when "surcharges" then each_year { |row| simulation.taxes_in(row.year).surcharge }
    else by_record { |record| of_record(metric, record) }
    end
  end

  # And over the whole plan, as METRICS says.
  def figure(metric)
    case METRICS.fetch(metric).kind
    when :flow then by_year(metric).values.sum
    when :stock then by_year(metric).values.last
    when :rate then share(taxes.values.sum, taxed.values.sum { |income| income.fetch(:total) })
    end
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
    figure("effective_rate")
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

    def each_year
      simulation.rows.to_h { |row| [ row.year, yield(row) ] }
    end

    def by_record
      simulation.records.to_h { |record| [ record.year, yield(record).to_d / simulation.inflation_to_end_of(record.year) ] }
    end

    def of_record(metric, record)
      case metric
      when "withdrawals" then record.withdrawal
      when "required" then record.accounts.required.values.sum
      when "conversions" then record.converted.values.sum
      when "harvesting" then record.harvested.values.sum
      when "shielding" then record.shielded
      end
    end

    # What each year's tax is on.
    def taxed
      @taxed ||= each_year { |row| simulation.taxed_in(row.year) }
    end

    def share(part, whole)
      whole.positive? ? part / whole : BigDecimal("0")
    end

    def estates
      @estates ||= begin
        untaxed = simulation.untaxed_by_year
        each_year do |row|
          beside = @beside.fetch(row.year)
          held = untaxed.fetch(row.year)
          RetirementPlan::Estate.new(terms: @terms, savings: row.end_value_real, untaxed: held.fetch(:income), gain: held.fetch(:gain),
                                     property: beside.property, other: beside.vehicles + beside.other, debts: beside.debts)
        end
      end
    end
end
