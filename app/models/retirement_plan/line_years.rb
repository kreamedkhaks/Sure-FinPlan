# What a plan's lines come to in every year, one by one, in today's money and in
# the family's currency.
#
# Income is as it was entered: before tax, and without what an employer adds,
# unlike what the simulation works with.
class RetirementPlan::LineYears
  # Lines of one kind, as a page lists them.
  GROUPS = { income: %i[work benefits other one_time], spending: %i[living home loans one_time] }.freeze

  def self.group_of(stream)
    return :one_time if stream.one_off?

    if stream.income?
      return :work if stream.work?

      stream.income_type.in?(RetirementPlan::Stream::BENEFIT_TYPES) ? :benefits : :other
    elsif stream.repayment? then :loans
    else stream.home_cost ? :home : :living
    end
  end

  attr_reader :streams, :simulation

  # @param streams [Array<RetirementPlan::Stream>] the lines to follow
  def initialize(streams, simulation:)
    @streams = streams
    @simulation = simulation
  end

  # Each group that has lines, with them.
  def self.grouped(streams, side:)
    lines = streams.group_by { |stream| group_of(stream) }
    GROUPS.fetch(side).filter_map { |group| [ group, lines[group] ] if lines[group] }
  end

  # A line's amount by year, 0 in the years it isn't paid.
  def amounts_of(stream)
    by_stream.fetch(stream.id)
  end

  def total_in(year, lines = streams)
    lines.sum(BigDecimal("0")) { |stream| amounts_of(stream).fetch(year) }
  end

  # The first year any of the lines is paid; nil when none ever is.
  def first_paid_year(lines)
    years.find { |year| total_in(year, lines).positive? }
  end

  # An average year once retired; nil for a plan that ends with its work.
  def average_retired_year
    retired = years.select { |year| year > simulation.retirement_year }
    retired.sum(BigDecimal("0")) { |year| total_in(year) } / retired.size if retired.any?
  end

  def total
    years.sum(BigDecimal("0")) { |year| total_in(year) }
  end

  private
    def years
      @years ||= (simulation.first_year..simulation.last_year).to_a
    end

    def by_stream
      @by_stream ||= begin
        amounts = years.index_with { |year| simulation.line_amounts_in(year) }
        streams.to_h do |stream|
          [ stream.id, amounts.transform_values { |lines| lines.fetch(stream.id, BigDecimal("0")) / stream.simulated_share } ]
        end
      end
    end
end
