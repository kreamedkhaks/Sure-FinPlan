# The most that can go into a plan's retirement accounts each year, under the
# U.S. limits or one the user set.
#
# Pure, like RetirementPlan::Simulation. The limits grow with the plan's
# inflation from their table's year, as RetirementPlan::Taxes has its brackets
# do. Left out: that they don't rise until they reach a round number, and the
# limits an income puts on who can use an IRA.
class RetirementPlan::ContributionLimits
  TABLE = Rails.application.config_for(:us_contribution_limits)
  YEAR = TABLE.fetch(:year)

  # Which limit an account has, by its subtype.
  RULES = {
    "401k" => :workplace, "roth_401k" => :workplace, "403b" => :workplace, "tsp" => :workplace, "457b" => :"457b",
    "simple_ira" => :simple_ira, "sep_ira" => :sep_ira, "ira" => :ira, "roth_ira" => :ira, "hsa" => :hsa
  }.freeze

  # What fits under the limit: `own` with the `catch_up` in it, and `employer`.
  Allowed = Data.define(:own, :catch_up, :employer)

  # @param birth_years [Array<Integer>] of the user and of their partner, by earner
  # @param family [Boolean] whether health insurance covers more than one
  def initialize(birth_years:, inflation_rate: 0, family: false)
    @birth_years = birth_years
    @inflation = 1 + inflation_rate.to_d
    @family = family
  end

  # What a digest of a plan's inputs reads.
  def to_h
    { birth_years: @birth_years, inflation: @inflation, family: @family, table: TABLE }
  end

  # The most of one kind of a year's limit, in its money.
  def amount(rule, part, year)
    TABLE.dig(:limits, rule, part).to_i * level(year)
  end

  def catch_up(rule, earner, year)
    table = TABLE.fetch(:limits).fetch(rule)
    age = year - (@birth_years[earner] || @birth_years.first)
    amount = table.fetch(:catch_up, []).reverse_each.find { |from, _| age >= from }&.last.to_i
    table[:fixed_catch_up] ? amount.to_d : amount * level(year)
  end

  # What is left of a year's limits as contributions use them up. `share` is the
  # part of the year that counts, and `prices` what they have grown by from the
  # plan's start, for a limit in today's money.
  def in_year(year, share: 1, prices: 1)
    Left.new(self, year, share: share, prices: prices, family: @family)
  end

  private
    def level(year)
      year > YEAR ? @inflation**(year - YEAR) : BigDecimal("1")
    end

    class Left
      def initialize(limits, year, share:, prices:, family:)
        @limits = limits
        @year = year
        @share = share
        @prices = prices
        @family = family
        @used = Hash.new(BigDecimal("0"))
      end

      # @param contribution [RetirementPlan::Simulation::Contribution]
      def take(contribution, own:, employer:)
        rule = contribution.rule
        if contribution.yearly_limit
          own, employer = within(contribution.yearly_limit * @prices * @share, own, employer)
          Allowed.new(own: own, catch_up: BigDecimal("0"), employer: employer)
        elsif rule
          under(rule, contribution, own, employer)
        else
          Allowed.new(own: own, catch_up: BigDecimal("0"), employer: employer)
        end
      end

      private
        def under(rule, contribution, own, employer)
          person = [ rule, (contribution.earner unless rule == :hsa && @family) ]
          both = most(rule, rule == :hsa && @family ? :family : :both)
          base = both.positive? ? both : most(rule, :employee)
          extra = @limits.catch_up(rule, contribution.earner, @year) * @share

          # The usual limit fills first, and what is over it is catch-up.
          usual = [ own, left(person, base) ].min
          caught_up = [ own - usual, left([ :catch_up, rule, contribution.earner ], extra) ].min
          if both.positive?
            employer = [ employer, left(person, base) - usual ].min
            @used[person] += usual + employer
          else
            @used[person] += usual
            total = most(rule, :total)
            usual, employer = within_total([ rule, contribution.earner, contribution.account_id ], total, usual, employer) if total.positive?
          end
          @used[[ :catch_up, rule, contribution.earner ]] += caught_up

          Allowed.new(own: usual + caught_up, catch_up: caught_up, employer: employer)
        end

        def within_total(plan, total, own, employer)
          own, employer = within(left(plan, total), own, employer)
          @used[plan] += own + employer
          [ own, employer ]
        end

        # Theirs first, and then what the employer adds.
        def within(limit, own, employer)
          own = [ own, limit ].min
          [ own, [ employer, limit - own ].min ]
        end

        def most(rule, part)
          @limits.amount(rule, part, @year) * @share
        end

        def left(key, limit)
          [ limit - @used[key], 0 ].max
        end
    end
end
