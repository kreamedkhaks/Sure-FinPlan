# What a U.S. household owes in tax on a year's income: federal income tax and
# the tax on investment gains, payroll tax, state income tax, and the city or
# county tax where they live.
#
# Pure, like RetirementPlan::Simulation: every input is handed in. Knows nothing
# of accounts or of the order they are drawn on. What comes out of them arrives
# as the part that is taxed like income and the part that is a gain, so whatever
# decides on withdrawals can ask what they would cost.
#
# In Float, as a projection asks thousands of times, and rounded to the cent.
#
# Amounts are in the money of the year. Brackets grow with the plan's inflation
# from their tables' year. The amounts the law keeps fixed do not: the brackets
# and deductions of states that don't raise them with prices, where Social
# Security starts being taxed, the 3.8% on investment income and the 0.9% extra
# for Medicare. Nor do the amounts states leave out of retirement income.
#
# Left out: credits, itemized deductions and penalties. What income changes about
# health insurance is in RetirementPlan::HealthCosts.
# States tax dividends as they do gains.
class RetirementPlan::Taxes
  # Of one person. `untaxed_pay` is the part of their pay put into a workplace
  # plan before tax, and `other` is taxed as income without payroll tax.
  Person = Data.define(:pay, :self_employment, :untaxed_pay, :pension, :other, :social_security) do
    def initialize(pay: 0, self_employment: 0, untaxed_pay: 0, pension: 0, other: 0, social_security: 0)
      super(pay: pay.to_f, self_employment: self_employment.to_f, untaxed_pay: untaxed_pay.to_f, pension: pension.to_f, other: other.to_f,
            social_security: social_security.to_f)
    end

    def total
      pay + self_employment + pension + other + social_security
    end

    def scaled(factor)
      self.class.new(**to_h.transform_values { |amount| amount * factor })
    end
  end

  # What the accounts bring in: the part taxed as income, as from a 401(k) or an
  # IRA, the long-term gain on investments sold with dividends taxed like it, and
  # interest. With how much of each is the partner's, half when nothing says
  # whose it is.
  Drawn = Data.define(:income, :gain, :interest, :partner_income, :partner_gain, :partner_interest) do
    def self.of(owner, income: 0.0, gain: 0.0, interest: 0.0)
      share = { you: 0.0, partner: 1.0, both: 0.5 }.fetch(owner)
      new(income: income, gain: gain, interest: interest, partner_income: income * share, partner_gain: gain * share, partner_interest: interest * share)
    end

    def initialize(income: 0.0, gain: 0.0, interest: 0.0, partner_income: income / 2, partner_gain: gain / 2, partner_interest: interest / 2)
      super
    end

    def +(other)
      self.class.new(income: income + other.income, gain: gain + other.gain, interest: interest + other.interest,
                     partner_income: partner_income + other.partner_income, partner_gain: partner_gain + other.partner_gain,
                     partner_interest: partner_interest + other.partner_interest)
    end

    def -(other)
      self + other * -1
    end

    def *(factor)
      self.class.new(**to_h.transform_values { |amount| amount * factor })
    end
  end

  # A household's year. `withdrawals`, `gains` and `interest` are a Drawn's
  # income, gain and interest, with the partner's part of each.
  Income = Data.define(:people, :withdrawals, :gains, :interest, :partner_withdrawals, :partner_gains, :partner_interest) do
    def initialize(people: [], withdrawals: 0, gains: 0, interest: 0, partner_withdrawals: withdrawals.to_f / 2, partner_gains: gains.to_f / 2,
                   partner_interest: interest.to_f / 2)
      super(people:, withdrawals: withdrawals.to_f, gains: gains.to_f, interest: interest.to_f, partner_withdrawals:, partner_gains:, partner_interest:)
    end

    # With what comes out of the accounts added.
    def drawing(drawn)
      with(withdrawals: withdrawals + drawn.income, gains: gains + drawn.gain, interest: interest + drawn.interest,
           partner_withdrawals: partner_withdrawals + drawn.partner_income, partner_gains: partner_gains + drawn.partner_gain,
           partner_interest: partner_interest + drawn.partner_interest)
    end

    def total
      people.sum(&:total) + withdrawals + gains + interest
    end

    def scaled(factor)
      self.class.new(people: people.map { |person| person.scaled(factor) }, **to_h.except(:people).transform_values { |amount| amount * factor })
    end
  end

  # How an income stream is taxed: which of a Person's amounts it is, whose, and
  # the shares of what it brings in that are taxed and that went into a workplace
  # plan before tax. The employer's part is neither.
  Treatment = Data.define(:kind, :earner, :counted_share, :untaxed_share) do
    def self.for(stream)
      whole = 1 + stream.simulated_employer_rate
      new(kind: KINDS.fetch(stream.income_type), earner: RetirementPlan::Stream::EARNERS.index(stream.earner),
          counted_share: 1 / whole, untaxed_share: stream.pretax_rate / whole)
    end
  end
  KINDS = {
    "salary" => :pay, "bonus" => :pay, "side_work" => :self_employment, "pension" => :pension, "social_security" => :social_security, "other" => :other
  }.freeze

  # The income of what each stream brings in, as [ Treatment, amount ] pairs.
  def self.income(received)
    people = received.group_by { |treatment, _| treatment.earner }.transform_values do |theirs|
      amounts = Hash.new(0)
      theirs.each do |treatment, amount|
        amounts[treatment.kind] += amount * treatment.counted_share
        amounts[:untaxed_pay] += amount * treatment.untaxed_share
      end
      Person.new(**amounts)
    end
    Income.new(people: Array.new(RetirementPlan::Stream::EARNERS.size) { |earner| people[earner] || Person.new })
  end

  # `federal` is income tax with the tax on gains in it. `surcharge` is what
  # Medicare adds for the income and `subsidy` what comes off health insurance:
  # no tax, but settled with it.
  Bill = Data.define(:federal, :payroll, :state, :local, :surcharge, :subsidy) do
    def self.zero
      new(**members.index_with(BigDecimal("0")))
    end

    def initialize(federal:, payroll:, state:, local:, surcharge: BigDecimal("0"), subsidy: BigDecimal("0"))
      super
    end

    def +(other)
      self.class.new(**to_h.merge(other.to_h) { |_, mine, theirs| mine + theirs })
    end

    def -(other)
      self + other * -1
    end

    def *(factor)
      self.class.new(**to_h.transform_values { |amount| amount * factor })
    end

    # The tax.
    def total
      federal + payroll + state + local
    end

    # What the year pays more for health insurance than its premiums, or less.
    def health
      surcharge - subsidy
    end

    def due
      total + health
    end
  end

  # Where a household pays state and local tax. A nil `state` leaves both out.
  # `place` is a key of Tables.places, and `local_rate` the fraction charged
  # somewhere not in them.
  Residence = Data.define(:state, :place, :local_rate) do
    def initialize(state: nil, place: nil, local_rate: nil)
      super
    end
  end

  # What a residence's state and city charge: the state's brackets, what it makes
  # of money in retirement, and the local tax.
  Rules = Data.define(:state, :tables, :retirement, :local) do
    def self.of(residence, filing:)
      state = residence.state.presence&.to_sym
      new(state: state, tables: state ? Tables.state_tables(state, filing) : [], retirement: (Tables::RETIREMENT[state] if state) || {},
          local: Tables.local_rule(residence.state, residence.place, rate: residence.local_rate, joint: filing == :joint))
    end

    # The Tables::StateTable for a year, nil where the state has no income tax.
    def table_in(year)
      tables.reverse_each { |table| return table if year >= table.from }
      tables.first
    end
  end

  # A part of a year's income that is taxed at one `rate`, in percent: `amount`
  # of what fits between `from` and `upto`, which is nil for the highest.
  Band = Data.define(:rate, :from, :upto, :amount)

  # How the federal brackets of one return fill up in a year. Gains sit on top of
  # `income`, what else is taxed. `deduction` is what comes off before either.
  Filled = Data.define(:deduction, :income, :gains, :income_bands, :gains_bands)

  # More income than this doesn't hide a bracket's edge, and less is lost to
  # rounding.
  NEXT_INCOME = 100.0

  # The employee's part of Social Security, up to the most pay it counts, and
  # of Medicare. The self-employed pay both parts, on 92.35% of their profit.
  SOCIAL_SECURITY_RATE = 0.062
  MEDICARE_RATE = 0.0145
  SELF_EMPLOYED_SHARE = 0.9235
  # Fixed in law since they were set, for one person and for a couple.
  EXTRA_MEDICARE = { rate: 0.009, over: [ 200_000, 250_000 ] }.freeze
  INVESTMENT_INCOME = { rate: 0.038, over: [ 200_000, 250_000 ] }.freeze
  BENEFITS_HALF_TAXED = [ 25_000, 32_000 ].freeze
  BENEFITS_MOSTLY_TAXED = [ 34_000, 44_000 ].freeze
  # A further deduction for each person of 65 or over, until 2028, less 6% of
  # income over the limit.
  SENIOR_DEDUCTION = { amount: 6_000, until: 2028, over: [ 75_000, 150_000 ], less: 0.06 }.freeze
  SENIOR_AGE = 65

  # `birth_years` has everyone's whose income is counted, one or two. A couple
  # who file jointly are taxed on the two together, others each on their own.
  # `state`, `place` and `local_rate` are of the Residence they start in, and
  # `moves` the ones that milestones take them to, by the milestones' ids: they
  # count once #with_moments says when.
  def initialize(birth_years:, inflation_rate: 0, joint: false, state: nil, place: nil, local_rate: nil, moves: {})
    @birth_years = birth_years
    @inflation = 1 + inflation_rate.to_f
    @couple = joint && birth_years.size > 1
    @filing = @couple ? :joint : :single
    @column = @couple ? 1 : 0
    @moves = moves
    @moved = {}
    live_in([ [ 0, Residence.new(state:, place:, local_rate:) ] ])
  end

  # With each move from the first whole year after its milestone: a year is
  # taxed in one state. `moments` is a RetirementPlan::Simulation's.
  def with_moments(moments)
    dated = @moves.filter_map { |id, residence| [ moments[id], residence ] if moments[id] }.sort_by { |moment, _| moment.from }
    return self if dated.empty?

    years = dated.to_h { |moment, residence| [ moment.next_year, residence ] }.to_a
    @moved[years] ||= dup.tap { |taxes| taxes.send(:live_in, [ @residences.first, *years ]) }
  end

  def state_in(year)
    rules_in(year).state
  end

  # Kept, as the search for a retirement year asks about the same years again.
  def bill(year, income)
    @bills[[ year, income ]] ||= returns(income).map { |people, *amounts| owed_on(year, people, *amounts, received: received_by(people, *amounts, income)) }.sum(Bill.zero)
  end

  # How much more could come out of pre-tax accounts in a year before any of it
  # is taxed above the bracket of this rate in percent. `partner_share` is the
  # partner's part of it. To the cent, and never below zero. With `as: :gain` it
  # is how much more in gains, which count toward the bracket as well.
  def room(year, income, bracket:, partner_share: 0.5, as: :income)
    top = top_of(:brackets, year, bracket) or return Float::INFINITY
    return taxable_room(year, income, top: top, partner_share: partner_share, as: as) if as == :gain

    room_under(top, income, partner_share) { |*amounts| ordinary_taxable(year, *amounts) }
  end

  # The same before gains are taxed above this rate in percent.
  def gains_room(year, income, bracket:, partner_share: 0.5, as: :income)
    top = top_of(:gains, year, bracket) or return Float::INFINITY
    taxable_room(year, income, top: top, partner_share: partner_share, as: as)
  end

  # Before all that is taxed, gains included, comes to `top`.
  def taxable_room(year, income, top:, partner_share: 0.5, as: :income)
    room_under(top, income, partner_share, as: as) { |*amounts| all_taxable(year, *amounts) }
  end

  # Before the tax on investment income starts, which the law keeps fixed.
  def untaxed_investment_room(year, income, partner_share: 0.5, as: :income)
    income_room(year, income, top: INVESTMENT_INCOME[:over][@column], partner_share: partner_share, as: as)
  end

  # Before a return's income is over `top`, counted before deductions, with all
  # of Social Security in it when `benefits`.
  def income_room(year, income, top:, partner_share: 0.5, benefits: false, as: :income)
    room_under(top, income, partner_share, as: as) do |*amounts|
      gross, _, _, taxed = income_of(year, *amounts)
      benefits ? gross - taxed + amounts.first.sum { |person, _| person.social_security } : gross
    end
  end

  # What a year's federal income tax is on, after deductions.
  def taxable(year, income)
    returns(income).sum { |amounts| [ all_taxable(year, *amounts), 0 ].max }
  end

  # The share of the next dollars out of a pre-tax account that goes to tax, with
  # what they bring in of Social Security and push up of gains.
  def next_rate(year, income)
    more = income.drawing(Drawn.new(income: NEXT_INCOME))
    (bill(year, more).total - bill(year, income).total) / NEXT_INCOME
  end

  # A Filled for each return.
  def filled(year, income)
    table, level = Tables::FEDERAL.fetch(@filing), level(year, Tables::FEDERAL_YEAR)
    returns(income).map do |people, withdrawals, gains, interest|
      gross = income_of(year, people, withdrawals, gains, interest).first
      deduction = deduction(year, people.map { |_, birth_year| year - birth_year }, gross)
      taxable = [ gross - deduction, 0 ].max
      taxed_gains = [ gains, taxable ].min
      Filled.new(deduction: deduction, income: taxable - taxed_gains, gains: taxed_gains, income_bands: bands(table[:brackets], 0, taxable - taxed_gains, level),
                 gains_bands: bands(table[:gains], taxable - taxed_gains, taxable, level))
    end
  end

  # What each return says of a year: its `income` before deductions, the
  # `untaxed_benefits` of Social Security that leaves out, and everyone's age.
  Returned = Data.define(:income, :untaxed_benefits, :ages)

  def returned(year, income)
    returns(income).map do |people, *amounts|
      gross, _, _, taxed = income_of(year, people, *amounts)
      Returned.new(income: gross, untaxed_benefits: people.sum { |person, _| person.social_security } - taxed, ages: people.map { |_, birth_year| year - birth_year })
    end
  end

  def couple?
    @couple
  end

  def people
    @birth_years.size
  end

  # The age the oldest of them reaches in a year.
  def oldest_in(year)
    year - @birth_years.min
  end

  private
    # `residences` with the year each starts in, in order.
    def live_in(residences)
      @residences = residences
      @rules = residences.map { |from, residence| [ from, Rules.of(residence, filing: @filing) ] }
      @bills = {}
    end

    def rules_in(year)
      @rules.reverse_each { |from, rules| return rules if year >= from }
    end

    # What of the income between two amounts falls in each bracket.
    def bands(table, from, to, level)
      table.each_with_index.map do |(rate, starts), index|
        starts *= level
        ends = table[index + 1]&.last&.*(level)
        Band.new(rate: rate, from: starts, upto: ends, amount: ([ to, ends || to ].min - [ from, starts ].max).clamp(0..))
      end
    end

    # The least room any return has, for what it counts as the block says.
    def room_under(top, income, partner_share, as: :income, &counted)
      filed = returns(income)
      shares = filed.one? ? [ 1.0 ] : [ 1.0 - partner_share, partner_share.to_f ]
      filed.zip(shares).filter_map { |amounts, share| room_on(top, *amounts, as: as, &counted) / share if share.positive? }.min
    end

    # Of one return. More income can bring in more of Social Security and leave
    # less of a deduction, so where it meets the top is searched for.
    def room_on(top, people, withdrawals, gains, interest, as:)
      left = ->(more) { top - (as == :gain ? yield(people, withdrawals, gains + more, interest) : yield(people, withdrawals + more, gains, interest)) }
      low, high = 0.0, left.call(0)
      return 0.0 if high <= 0
      # A dollar counts for one at least, so there is never room for more.
      return high if left.call(high) >= -0.005

      while high - low > 0.01
        middle = (low + high) / 2
        left.call(middle) >= 0 ? low = middle : high = middle
      end
      low
    end

    # Before it is held to zero, so that an unused deduction is room as well.
    def ordinary_taxable(year, people, withdrawals, gains, interest)
      gross, _, ordinary, benefits = income_of(year, people, withdrawals, gains, interest)
      ordinary + benefits - deduction(year, people.map { |_, birth_year| year - birth_year }, gross)
    end

    def all_taxable(year, people, withdrawals, gains, interest)
      ordinary_taxable(year, people, withdrawals, gains, interest) + gains
    end

    # Where the bracket of this rate ends that year; nil for the last one.
    def top_of(table, year, rate)
      brackets = Tables::FEDERAL.fetch(@filing).fetch(table)
      top = brackets[brackets.index { |one, _| one == rate } + 1]&.last
      top && top * level(year, Tables::FEDERAL_YEAR)
    end

    # Who files together, with their share of what comes out of the accounts.
    def returns(income)
      people = @birth_years.each_with_index.map { |birth_year, index| [ income.people[index] || Person.new, birth_year ] }
      return [ [ people, income.withdrawals, income.gains, income.interest ] ] if @couple || people.one?

      yours, theirs = people
      [ [ [ yours ], income.withdrawals - income.partner_withdrawals, income.gains - income.partner_gains, income.interest - income.partner_interest ],
        [ [ theirs ], income.partner_withdrawals, income.partner_gains, income.partner_interest ] ]
    end

    def owed_on(year, people, withdrawals, gains, interest, received:)
      gross, self_employment_tax, ordinary, benefits = income_of(year, people, withdrawals, gains, interest)
      ages = people.map { |_, birth_year| year - birth_year }

      here = rules_in(year)
      federal = federal_tax(year, ages, gross, gains, interest)
      state, state_taxable = state_tax(here, year, people, ages, ordinary:, received:, gains:, benefits:, gross:, federal:)
      amounts = {
        federal: federal, payroll: self_employment_tax + payroll_tax(year, people),
        state: state, local: local_tax(here, year, people, gains + interest, state, state_taxable)
      }
      Bill.new(**amounts.transform_values { |amount| amount.round(2).to_d })
    end

    # All of it, the tax on self-employment, what isn't a gain or a benefit, and
    # the part of Social Security that counts.
    def income_of(year, people, withdrawals, gains, interest)
      self_employment_tax = people.sum { |person, _| self_employment_tax(year, person) }
      earned = people.sum { |person, _| person.pay + person.self_employment - person.untaxed_pay } - self_employment_tax / 2
      ordinary = earned + people.sum { |person, _| person.pension + person.other } + withdrawals + interest
      benefits = taxed_benefits(people.sum { |person, _| person.social_security }, ordinary + gains)
      [ ordinary + gains + benefits, self_employment_tax, ordinary, benefits ]
    end

    def deduction(year, ages, gross)
      table = Tables::FEDERAL.fetch(@filing)
      seniors = ages.count { |age| age >= SENIOR_AGE }
      (table[:deduction] + table[:aged] * seniors) * level(year, Tables::FEDERAL_YEAR) + senior_deduction(year, gross) * seniors
    end

    def federal_tax(year, ages, gross, gains, interest)
      table = Tables::FEDERAL.fetch(@filing)
      level = level(year, Tables::FEDERAL_YEAR)

      taxable = [ gross - deduction(year, ages, gross), 0 ].max
      taxed_gains = [ gains, taxable ].min
      on_investments = [ gains + interest, gross - INVESTMENT_INCOME[:over][@column] ].min.clamp(0..) * INVESTMENT_INCOME[:rate]

      # Gains sit on top of other income, which decides the rate they start at.
      brackets(table[:brackets], taxable - taxed_gains, level) + on_investments +
        brackets(table[:gains], taxable, level) - brackets(table[:gains], taxable - taxed_gains, level)
    end

    def senior_deduction(year, gross)
      return 0 if year > SENIOR_DEDUCTION[:until]

      (SENIOR_DEDUCTION[:amount] - (gross - SENIOR_DEDUCTION[:over][@column]).clamp(0..) * SENIOR_DEDUCTION[:less]).clamp(0..)
    end

    # The part of Social Security that is income: none, up to half and up to
    # 85%, by the other income with half the benefits.
    def taxed_benefits(benefits, other)
      return 0.0 if benefits.zero?

      combined = other + benefits / 2
      half, most = BENEFITS_HALF_TAXED[@column], BENEFITS_MOSTLY_TAXED[@column]
      up_to_most = [ [ combined - half, 0 ].max / 2, benefits / 2, (most - half) / 2.0 ].min

      [ (combined - most).clamp(0..) * 0.85 + up_to_most, benefits * 0.85 ].min
    end

    def payroll_tax(year, people)
      on_pay = people.sum { |person, _| [ person.pay, benefit_limit(year) ].min * SOCIAL_SECURITY_RATE + person.pay * MEDICARE_RATE }
      earned = people.sum { |person, _| person.pay + person.self_employment * SELF_EMPLOYED_SHARE }
      on_pay + (earned - EXTRA_MEDICARE[:over][@column]).clamp(0..) * EXTRA_MEDICARE[:rate]
    end

    def self_employment_tax(year, person)
      profit = person.self_employment * SELF_EMPLOYED_SHARE
      counted = [ profit, (benefit_limit(year) - person.pay).clamp(0..) ].min
      (counted * SOCIAL_SECURITY_RATE + profit * MEDICARE_RATE) * 2
    end

    def benefit_limit(year)
      RetirementPlan::SocialSecurity::PAY_LIMIT * level(year, RetirementPlan::SocialSecurity::YEAR)
    end

    # The tax and the income it is on, which some local taxes go by too.
    def state_tax(here, year, people, ages, ordinary:, received:, gains:, benefits:, gross:, federal:)
      return [ 0.0, 0.0 ] if here.state.nil?

      rules = here.retirement[:gains] || {}
      own = own_gains_tax(rules, gains, gross, level(year, Tables::STATES_YEAR))
      table = here.table_in(year) or return [ own, 0.0 ]

      income = ordinary - left_out(here, received, ages, here.retirement[:own_income] ? gross - benefits : gross) + state_benefits(here, benefits, ages, gross)
      income += people.sum { |person, _| person.untaxed_pay } if here.retirement[:taxes_contributions]
      income -= federal_tax_off(table, federal, gross, year)
      counted = gains * rules.fetch(:share, 1)
      seniors = ages.count { |age| age >= SENIOR_AGE }
      taxable = state_taxable(table, income + counted, year, seniors)
      tax = state_brackets(table, taxable, year)
      if rules[:cap]
        without = state_taxable(table, income, year, seniors)
        tax = [ tax, state_brackets(table, without, year) + (taxable - without) * rules[:cap] / 100 ].min
      end

      [ [ tax - state_credit(table, gross, year, seniors), 0 ].max + own, taxable ]
    end

    def state_taxable(table, income, year, seniors)
      [ income - (table.deduction + table.aged * seniors) * state_level(table, :deduction, year), 0 ].max
    end

    def state_credit(table, gross, year, seniors)
      return 0.0 if table.credit_upto && gross > table.credit_upto[@column]

      (table.credit + table.aged_credit * seniors) * state_level(table, :deduction, year)
    end

    # What a state lets a return take off for federal income tax.
    def federal_tax_off(table, federal, gross, year)
      rule = table.federal_tax or return 0.0

      over, gone = rule[:over][@column], rule[:gone][@column]
      [ federal, rule[:most] * state_level(table, :deduction, year) ].min * ((gone - gross) / (gone - over).to_f).clamp(0, 1)
    end

    def state_brackets(table, taxable, year)
      level = state_level(table, :brackets, year)
      return brackets(table.brackets, taxable, level) unless table.top_fixed

      *lower, (rate, top) = table.brackets
      brackets([ *lower.map { |one, from| [ one, [ from * level, top ].min ] }, [ rate, top ] ], taxable, 1.0)
    end

    # Only what the state's law raises with prices grows.
    def state_level(table, part, year)
      return 1.0 unless table.indexed.include?(part.to_s)

      level(year, part == :brackets ? table.year : Tables::STATES_YEAR)
    end

    def own_gains_tax(rules, gains, gross, level)
      tax = rules[:brackets] ? brackets(rules[:brackets], gains, level) : 0.0
      rules[:surtax] && gross > rules[:over][@column] ? tax + gains * rules[:surtax] / 100 : tax
    end

    # What each on a return receives of their own: pensions, what comes out of
    # accounts, and gains with interest.
    def received_by(people, withdrawals, gains, interest, income)
      drawn = [ [ withdrawals, gains + interest ] ]
      if people.many?
        partner = [ income.partner_withdrawals, income.partner_gains + income.partner_interest ]
        drawn = [ drawn.first.zip(partner).map { |all, theirs| all - theirs }, partner ]
      end
      people.zip(drawn).map { |(person, _), amounts| [ person.pension, *amounts ] }
    end

    # What the state leaves out of retirement income, by each person's age and
    # what is their own: one can't use what the other leaves unused.
    def left_out(here, received, ages, counted_income)
      rules = here.retirement[:retirement]
      return 0 if rules.nil? || (here.retirement[:limit] && counted_income > here.retirement[:limit][@column])

      counted = received.zip(ages).filter_map do |(pension, withdrawn, invested), age|
        rule = rules.select { |one| age >= one[:from] }.last or next
        [ rule, pension + (here.retirement[:pensions_only] ? 0 : withdrawn) + (here.retirement[:investments] ? invested : 0) ]
      end
      _, *shares = here.retirement[:above]&.reverse_each&.find { |from, *| counted_income > from }
      return counted.sum(&:last) * shares[@column] / 100 if shares.present?

      together = counted.first&.first&.dig(:joint) if @couple
      return [ counted.sum(&:last), together ].min if together

      counted.sum { |rule, amount| rule[:amount] == "all" ? amount : [ amount, rule[:amount] ].min }
    end

    def state_benefits(here, benefits, ages, gross)
      rule = here.retirement[:social_security]
      return 0 if rule.nil? || gross <= rule[:over][@column]

      taxed_for = rule[:exempt_from] ? ages.count { |age| age < rule[:exempt_from] }.fdiv(ages.size) : 1
      benefits * rule.fetch(:share, 1) * taxed_for
    end

    def local_tax(here, year, people, investment_income, state_tax, state_taxable)
      local = here.local or return 0.0

      earned = people.sum { |person, _| person.pay + person.self_employment }
      return (local[:yearly] * people.count { |person, _| (person.pay + person.self_employment).positive? }).to_f * level(year, Tables::STATES_YEAR) if local[:yearly]

      base = case local[:base]
      when "pay" then earned
      when "state" then state_taxable
      when "state_tax" then state_tax
      when "income" then [ earned - people.sum { |person, _| person.untaxed_pay } + investment_income - local[:exemption] * people.size, 0 ].max
      end
      local[:brackets] ? brackets(local[:brackets], base, state_level(here.table_in(year), :brackets, year)) : base * local[:rate] / 100
    end

    def brackets(table, taxable, level)
      tax = 0.0
      table.each_with_index do |(rate, from), index|
        from *= level
        break if taxable <= from

        upto = table[index + 1] ? table[index + 1][1] * level : taxable
        tax += ((taxable < upto ? taxable : upto) - from) * rate / 100
      end
      tax
    end

    # Prices against a table's year; a year before it uses the table as it is.
    def level(year, table_year)
      year > table_year ? @inflation**(year - table_year) : 1.0
    end
end
