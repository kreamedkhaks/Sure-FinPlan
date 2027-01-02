# A user's retirement plan: the settings behind the FIRE figures.
#
# Per user, not per family: the figures a plan drives are built from the
# accounts its user can see (see #projection), so a family-level plan would
# project a different set of accounts for each member who opened it.
class RetirementPlan < ApplicationRecord
  include Variants, AccountGrowth, TypeGrowth, Homes, BracketTaxes, WithdrawalOrder, EstateTerms, TaxStrategies

  belongs_to :user
  has_many :purchases, class_name: "RetirementPlan::Purchase", dependent: :destroy
  has_many :streams, -> { preload(contributions: :account) }, class_name: "RetirementPlan::Stream", inverse_of: :retirement_plan, dependent: :destroy
  has_many :custom_milestones, -> { in_order }, class_name: "RetirementPlan::Milestone", dependent: :destroy
  has_many :funding_links, class_name: "RetirementPlan::FundingAccount", dependent: :destroy

  # Milestones can follow each other, so none can go while another's criteria
  # stand.
  before_destroy :clear_milestone_criteria, prepend: true

  validates :safe_withdrawal_rate, presence: true,
                                   numericality: { greater_than: 0, less_than_or_equal_to: 1 }
  validates :expected_annual_return, presence: true,
                                     numericality: { greater_than: -1, less_than_or_equal_to: 1 }
  # Blank means "derive it from income and expenses", which is a different
  # answer from an explicit zero.
  validates :savings_rate, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 },
                           allow_nil: true
  validate :percent_inputs_are_numbers

  # The year-by-year planner. Mirrors the database checks.
  MODES = %w[traditional fire].freeze
  END_AGES = 50..120
  validates :end_age, numericality: { only_integer: true, in: END_AGES }
  validates :birth_year, :partner_birth_year, numericality: { only_integer: true, greater_than_or_equal_to: 1900, less_than_or_equal_to: 2100 },
                                              allow_nil: true
  # Blank counts as January.
  validates :birth_month, :partner_birth_month, numericality: { only_integer: true, in: 1..12 }, allow_nil: true
  PERSON_NAME_LIMIT = 40
  validates :partner_name, length: { maximum: PERSON_NAME_LIMIT }
  validates :inflation_rate, presence: true, numericality: { greater_than: -1, less_than_or_equal_to: 1 }
  validates :mode, inclusion: { in: MODES }

  # Monte Carlo. Mirrors the database checks.
  validates :withdrawal_cut, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }
  validates :return_volatility, presence: true, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }
  validates :success_target, presence: true, numericality: { greater_than: 0, less_than_or_equal_to: 1 }

  # Pay before retirement: a raise against inflation, and a stretch of years on
  # part of it. Mirrors the database checks.
  PAY_GROWTH_LIMIT = BigDecimal("0.2")
  before_validation -> { self.pay_growth_rate ||= 0 }
  validates :pay_growth_rate, numericality: { greater_than_or_equal_to: -PAY_GROWTH_LIMIT, less_than_or_equal_to: PAY_GROWTH_LIMIT }
  with_options if: :part_time? do
    validates :part_time_share, numericality: { greater_than_or_equal_to: 0, less_than: 1 }
    validates :part_time_from, numericality: { only_integer: true }
    validates :part_time_to, numericality: { only_integer: true, greater_than_or_equal_to: ->(plan) { plan.part_time_from || 0 } }
  end

  PERCENT_ATTRIBUTES = %i[safe_withdrawal_rate expected_annual_return savings_rate inflation_rate return_volatility withdrawal_cut success_target
                          pay_growth_rate part_time_share].concat(EstateTerms::RATES, TypeGrowth::STORED.map { |type| :"#{type}_growth_rate" }).freeze

  # The form speaks in percent; the columns hold fractions. Blank stays blank,
  # which for the savings rate means "derive it". Input that is not a number
  # is refused, not read as zero: "abc".to_d is 0, and an explicit 0% savings
  # rate switches off the derived one. The attribute keeps what it held, and
  # the error sits on the field the user typed into.
  PERCENT_ATTRIBUTES.each do |attribute|
    define_method(:"#{attribute}_percent") do
      value = public_send(attribute)
      value && (value * 100)
    end

    define_method(:"#{attribute}_percent=") do |percent|
      non_numeric_percents.delete(attribute)

      if percent.blank?
        public_send(:"#{attribute}=", nil)
      elsif (parsed = BigDecimal(percent.to_s.strip, exception: false))
        public_send(:"#{attribute}=", parsed / 100)
      else
        non_numeric_percents << attribute
      end
    end
  end

  def withdrawal_cut
    growth_rates.fetch("withdrawal_cut", "0").to_d
  end

  def withdrawal_cut=(rate)
    self.growth_rates = rate.to_d.zero? ? growth_rates.except("withdrawal_cut") : growth_rates.merge("withdrawal_cut" => rate.to_d.to_s("F"))
  end

  # The age they turn in the year they retire; nil until both years are known.
  def retirement_age
    retirement_date.year - birth_year if retirement_date && birth_year
  end

  def retirement_month
    retirement_date&.month
  end

  # Moves the retirement date to the year they turn `age`, on the same day, or
  # on the first of another `month`. A first date falls in their birth month.
  def retire_at(age:, month: nil)
    age = Integer(age.to_s, exception: false)
    month = Integer(month.to_s, exception: false)&.clamp(1, 12)
    year = age && birth_year ? birth_year + age.clamp(0, END_AGES.end) : retirement_date&.year
    return if year.nil?

    kept = retirement_date || Date.new(year, birth_month || 1, 1)
    month ||= kept.month
    last_day = Date.new(year, month, -1).day
    self.retirement_date = Date.new(year, month, month == kept.month ? [ kept.day, last_day ].min : 1)
  end

  # The account types whose balance is money the user could live off:
  # cash, and what is invested. A property or a vehicle is wealth, but not a
  # portfolio a withdrawal rate can be applied to.
  LIQUID_AND_INVESTMENT_TYPES = %w[Depository Investment Crypto].freeze

  # Money moved into an investment account is spending in IncomeStatement
  # while the family counts it so (investment_contributions_as_spending, on by
  # default), which can be right for a budget. For a FIRE plan it is always
  # saving: counted as spending, it would raise the FI number and lower the
  # derived savings rate at once. So the plan leaves it out whatever the
  # family's setting. Loan payments stay in the spending behind the savings
  # rate, because until a loan is paid off they are money the user has to
  # find every month.
  SAVING_KINDS = %w[investment_contribution].freeze

  # Living costs, which the FI number is built from, leave out loan payments
  # as well as contributions: a loan payment stops when the loan is paid off,
  # so it is not spending a retired portfolio has to fund every year. The
  # planner seeds its living-costs stream from the same figure, and each loan
  # gets its own stream, so counting its payment here too would count it twice.
  LIVING_COSTS_EXCLUDED_KINDS = %w[investment_contribution loan_payment].freeze

  # `as_of` dates the balances and the 12 whole months that living costs, and
  # the spending and income medians behind the savings rate, are read over.
  #
  # The assets come first: converting them can fetch and store a missing rate,
  # and the medians read stored rates only. Every account is converted, linked
  # or not, since the medians take in every account's spending.
  def projection(as_of:)
    assets_as_of(as_of)
    current_assets = funding_total(as_of)
    return RetirementPlan::Projection.new(current_assets:, safe_withdrawal_rate:, own_income: true, **own_figures(as_of)) if own_income?

    RetirementPlan::Projection.new(
      annual_living_costs: annual_living_costs(as_of) + annual_home_costs(as_of),
      annual_expenses: annual_expenses(as_of),
      annual_income: annual_income(as_of),
      current_assets: current_assets,
      safe_withdrawal_rate: safe_withdrawal_rate,
      savings_rate: savings_rate
    )
  end

  # Only the savings side of #projection: tracked income, spending and the
  # saved rate, without the balances and living costs #projection converts
  # and queries. Its FI number and progress are left empty.
  def savings_projection(as_of:)
    return RetirementPlan::Projection.new(current_assets: 0, safe_withdrawal_rate:, own_income: true, **own_figures(as_of)) if own_income?

    RetirementPlan::Projection.new(annual_living_costs: 0, annual_expenses: annual_expenses(as_of), annual_income: annual_income(as_of),
                                   current_assets: 0, safe_withdrawal_rate: safe_withdrawal_rate, savings_rate: savings_rate)
  end

  def annual_income(as_of)
    income_statement.median_income(interval: "month", period: living_costs_period(as_of)).to_d * 12
  end

  def annual_expenses(as_of)
    income_statement.median_expense(interval: "month", excluding_kinds: SAVING_KINDS, period: living_costs_period(as_of)).to_d * 12
  end

  # --- The year-by-year planner ---------------------------------------------

  # The year-by-year projection for a traditional plan, retiring on the plan's
  # date (or on 1 January of #planned_retirement_year when that date is past,
  # or of `retirement_year`, when given). Nil until the plan has
  # a birth year and a retirement date: without them there is no end age and
  # no retirement to plan to. Nil too when retirement falls after the end age,
  # since there is then no retirement inside the plan to fund, and while the
  # plan has no spending from that year on (see #retirement_spending?). A FIRE
  # plan retires in the month the solver answers, `retirement_on`, so its date's
  # day is never read. `without_spending` projects a plan still being set up,
  # before its spending is known.
  def simulation(as_of:, retirement_year: planned_retirement_year(as_of: as_of), retirement_on: retirement_day_in(retirement_year), without_spending: false)
    return nil if retirement_year.nil? || !years_to_plan?(as_of: as_of)
    return nil if retirement_year > birth_year + end_age
    return nil unless without_spending || (plannable?(as_of) && retirement_spending?(as_of: as_of, retirement_year: retirement_year))

    RetirementPlan::Timeline.simulate(**simulation_inputs(as_of:), retirement_year: retirement_year,
                                      retirement_on: retirement_on)
  end

  # The milestones on the path the planner draws: a quarter, a half, three
  # quarters and all of #projection's FI number, and Coast FI measured to the
  # plan's retirement date (in FIRE mode to 1 January of its year). The page
  # hands in the simulation it draws, so in FIRE mode they follow the path to
  # the solved retirement year.
  #
  # Coast FI needs the plan's saved retirement date. A FIRE plan that leaves
  # the date blank and relies on the solver gets the four FI milestones and
  # no Coast FI; the page should say why rather than show nothing.
  def milestones(as_of:, simulation: self.simulation(as_of: as_of), projection: nil)
    return [] if simulation.nil? || !plannable?(as_of)

    RetirementPlan::Milestones.new(
      values: simulation.real_values, as_of: as_of, current_assets: simulation.current_assets,
      fi_number: (projection || self.projection(as_of: as_of)).fi_number,
      expected_annual_return: expected_annual_return, inflation_rate: inflation_rate,
      retirement_on: mode == "fire" ? retirement_date&.beginning_of_year : retirement_date,
      path_retirement_on: simulation.retirement_on || Date.new(simulation.retirement_year, 1, 1), birth_year: birth_year,
      value_at_retirement: simulation.value_at_retirement
    ).all
  end

  # FIRE mode: the earliest month the money lasts from to the end age, among the
  # years that still have spending to fund. Nil while there are no years to
  # plan or no spending in any of them.
  def solve(as_of:)
    return nil unless plannable?(as_of)

    RetirementPlan::Solver.new(**simulation_inputs(as_of:)).call
  end

  # --- Monte Carlo -----------------------------------------------------------

  MONTE_CARLO_PATHS = 5_000

  # How many simulated markets answer for the plan.
  def monte_carlo_paths(as_of:)
    RetirementPlan::MonteCarlo.paths_for(MONTE_CARLO_PATHS, accounts: simulated_accounts(as_of: as_of))
  end

  # Fixed by the user, so the same inputs give the same answer on every visit
  # and two plans being compared meet the same markets: a difference between
  # them comes from the plans, not from the draw.
  def monte_carlo_seed
    Zlib.crc32(user_id.to_s)
  end

  # The run for this plan: retiring as #simulation does, or in
  # FIRE mode in the expected-returns year. Nil while the plan cannot be simulated, on the
  # same terms as #simulation: unsaved, no years
  # to plan, no retirement date, retirement after the end age, or no
  # spending from the retirement year on.
  def monte_carlo(as_of:)
    return nil if new_record? || !plannable?(as_of)

    year, day = monte_carlo_retirement(as_of)
    return nil if year.nil? || year > birth_year + end_age
    return nil unless retirement_spending?(as_of: as_of, retirement_year: year)

    projection = projection(as_of: as_of)
    RetirementPlan::MonteCarlo.new(
      simulation_inputs: simulation_inputs(as_of:), retirement_year: year,
      annual_income: projection.annual_income, savings_rate: projection.effective_savings_rate,
      volatility: return_volatility, withdrawal_cut: withdrawal_cut, seed: monte_carlo_seed, paths: MONTE_CARLO_PATHS,
      retirement_on: day, own_income: own_income?
    )
  end

  # The run's answers as plain values, so a caller can cache them. The
  # confident year is a full run for each candidate year and only FIRE mode
  # shows it, so it is searched for only there.
  def monte_carlo_result(as_of:)
    mc = monte_carlo(as_of: as_of)
    return nil if mc.nil?

    {
      as_of: as_of, retirement_year: mc.retirement_year, success_rate: mc.success_rate,
      stress_success_rate: mc.stress_success_rate,
      confident_year: (mc.confident_year(success_target) if mode == "fire"),
      percentiles: mc.percentiles, heatmap: mc.heatmap,
      expected_annual_return: mc.expected_annual_return, savings_rate: mc.savings_rate
    }
  end

  # The accounts a user may fund the plan from: the ones the default funding
  # set draws on. Anything else, a property say, has no balance the funding
  # total counts, so linking it would leave the plan with nothing.
  def eligible_funding_accounts
    finance_accounts.where(accountable_type: LIQUID_AND_INVESTMENT_TYPES)
  end

  # The accounts the plan draws on now: the linked ones that can still fund
  # it, or every eligible account when there are none.
  def funding_account_ids
    linked_funding_accounts.pluck(:id).presence || eligible_funding_accounts.pluck(:id)
  end

  # Adds an account to the ones that fund the plan, or takes it out. False
  # when that would leave none, which the plan would read as all of them.
  # With every eligible account in, the links go: the plan is back on the
  # default set, which takes in accounts added later.
  def update_funding(account, funds:)
    with_lock do
      eligible = eligible_funding_accounts.pluck(:id)
      chosen = funds ? funding_account_ids | [ account.id ] : funding_account_ids - [ account.id ]
      next false if chosen.empty?

      if (eligible - chosen).empty?
        funding_links.destroy_all
      else
        funding_links.where(account_id: eligible - chosen).destroy_all
        (chosen - funding_links.pluck(:account_id)).each { |id| funding_links.create!(account_id: id) }
      end
      true
    end
  end

  # What the funding accounts hold, in the family's currency.
  def funding_money(as_of:)
    Money.new(funding_total(as_of), user.family.currency)
  end

  # Converts the asset balances into the family's currency, which can fetch
  # and store a missing exchange rate from the provider. A caller about to
  # lock the plan's row calls this first, so that call is not made under the
  # lock; #seed_streams! and #projection reuse the result.
  def convert_assets(as_of:)
    assets_as_of(as_of)
  end

  # Seeds the plan's streams from the user's spending and loans, once. Called
  # by the controller after a save, never on a page view, with the page's
  # reference date. The row lock reloads the plan, so two saves that race
  # here seed once between them. The plan is marked seeded every time, so a
  # seeded stream the user deletes does not come back.
  def seed_streams!(as_of:)
    # with_lock reloads the row; a new record has none, and would either fail
    # on streams.create! or be saved here as a side effect.
    raise ArgumentError, "seed_streams! needs a saved plan" if new_record?

    # As in #projection, converting the assets first can fetch and store a
    # missing rate the living-costs median then reads. Done before with_lock
    # rather than inside it, so the provider call does not run under that lock.
    # A caller that takes the lock earlier calls #convert_assets first.
    assets_as_of(as_of)

    with_lock do
      next if streams_seeded_on.present?

      seed_living_costs(as_of)
      loan_lines(as_of: as_of).each { |line| streams.create!(**line) }
      update!(streams_seeded_on: as_of)
    end
  end

  # Has the plan save what its own income leaves after its own spending, not
  # what the user's transactions show. The spending is seeded from them if it
  # never was, for the user to edit; the income never is.
  def start_own_income!(as_of:)
    seed_streams!(as_of: as_of)
    update!(own_income: true)
    @streams_as_of = nil
  end

  # A year of living costs as the user's transactions show them.
  def living_costs_to_start_from(as_of:)
    annual_living_costs(as_of)
  end

  # Each loan's repayment as a line of a plan, at the payment in force on the
  # reference date, until the month its projection pays it off. A loan its
  # repayment no longer clears has no payoff date, but the contract still asks
  # for that repayment until maturity, so its line ends there. A loan whose
  # projection does not apply (nothing left to pay, or no payments left) has
  # none rather than an invented figure. The repayment is kept in the loan's
  # own currency and converted when the plan is simulated, as any line is, so
  # a loan with no rate yet has one all the same and is counted by
  # #unconverted_stream_count until the rate arrives.
  def loan_lines(as_of:)
    finance_accounts.where(accountable_type: "Loan").includes(:accountable).filter_map { |account| loan_line(account, as_of: as_of) }
  end

  # The expense one loan's repayments are; nil where its terms don't say.
  def loan_line(account, as_of:)
    projection = Loan::PayoffProjection.new(account.accountable, as_of: as_of)
    return unless projection.applicable?

    schedule = account.accountable.amortization_schedule
    payment = schedule&.payment_in_force(as_of)
    return if payment.nil?

    end_date = projection.payoff_date || schedule.payoff_date
    # Twelve: AmortizationSchedule#payment_schedule is monthly.
    { kind: "expense", source: "seeded_loan", indexed: false, valued_on: as_of, account: account, name: account.name,
      annual_amount: payment.amount * 12, currency: payment.currency.iso_code, end_year: end_date.year, end_month: end_date.month }
  end

  # The things beside the savings, and the debts, that the user can add and
  # change in the plan.
  def belongings
    finance_accounts.where(accountable_type: RetirementPlan::Belonging::TYPES).includes(:accountable)
  end

  # Accounts left out of the asset total for want of an exchange rate on the
  # reference date. The card says so rather than showing a quietly low figure.
  def unconverted_account_count(as_of:)
    funding_assets(as_of).unconverted_count
  end

  # Whether a retirement in `retirement_year` has spending to fund: an
  # expense the simulation counts, or a one-off it pays, in a year from then
  # to the end-age year.
  # Without one every withdrawal is zero, so the retirement would last on no
  # money at all, and the page should ask for spending instead.
  def retirement_spending?(as_of:, retirement_year: as_of.year)
    return false if birth_year.nil?

    last = last_spending_year(streams_as_of(as_of).streams, as_of: as_of, retirement_year: retirement_year)
    last.present? && last >= retirement_year
  end

  # The year a traditional plan retires in: the year of its retirement date,
  # or the reference year when that date is already past, since the plan
  # runs from the reference year. Nil without a retirement date.
  def planned_retirement_year(as_of:)
    [ retirement_date.year, as_of.year ].max if retirement_date
  end

  # Whether the plan has years to plan: its owner born by the reference year
  # and the end age not yet past.
  def years_to_plan?(as_of:)
    birth_year.present? && birth_year <= as_of.year && birth_year + end_age >= as_of.year
  end

  # The first day of the month its owner reaches an age in.
  def month_of_age(age)
    Date.new(birth_year + age, birth_month || 1, 1)
  end

  # Whether any part of a part-time stretch is filled in.
  def part_time?
    [ part_time_share, part_time_from, part_time_to ].any?
  end

  # The loan repayments among the plan's lines that end, and are still being
  # paid at `as_of`, in the family's currency.
  def loan_repayments(as_of:)
    streams_as_of(as_of).repayments
  end

  # What the timeline settles the plan's milestones from. Balances outside the
  # plan are read only when a milestone looks at them.
  def milestone_inputs(as_of:)
    metrics = timeline_milestones.flat_map(&:criteria).map(&:metric)
    { milestones: timeline_milestones, wealth: (wealth_as_of(as_of) if metrics.intersect?(%w[net_worth debt])),
      account_detail: (account_pool(as_of: as_of) if metrics.include?("account")) }
  end

  # When each milestone happens, by id, on the path the planner shows. Without
  # one, as before a retirement date is set, only dates place any.
  def milestone_moments(as_of:)
    simulation = RetirementPlan::Outlook.new(self, as_of: as_of).simulation
    return simulation.moments if simulation
    return {} if birth_year.nil?

    RetirementPlan::Timeline::Calendar.new(milestones: timeline_milestones, first_year: as_of.year, first_month: as_of.month, last_year: birth_year + end_age,
                                           **retirement_on_calendar(planned_retirement_year(as_of: as_of))).moments
  end

  # Whether dates alone place a milestone, so its year is known ahead.
  def dated_milestone?(id)
    RetirementPlan::Timeline::Calendar.new(milestones: custom_milestones.includes(:criteria).map(&:to_timeline), retirement_year: nil,
                                           first_year: nil, last_year: nil).dated?(id)
  end

  # Streams left out of the simulation for want of an exchange rate into the
  # family's currency. An expense left out makes the plan look better than it
  # is, so the page should warn when this is above zero.
  def unconverted_stream_count(as_of:)
    streams_as_of(as_of).left_out.size
  end

  # Whether spending left out for want of a rate would count from
  # `retirement_year` on, once its rate arrives: what the plan waits on
  # rather than has none of.
  def unconverted_retirement_spending?(as_of:, retirement_year:)
    return false if birth_year.nil?

    last = last_spending_year(streams_as_of(as_of).left_out, as_of: as_of, retirement_year: retirement_year)
    last.present? && last >= retirement_year
  end

  # What can go into its retirement accounts a year.
  def contribution_limits
    RetirementPlan::ContributionLimits.new(birth_years: [ birth_year, partner_birth_year || birth_year ], inflation_rate: inflation_rate, family: partner? || children.present?)
  end

  # What the plan buys, replacements too, with the dates `moments` gives those
  # that follow a milestone. One whose milestone isn't among them is left out.
  def purchase_schedules(as_of:, moments: {})
    earliest = RetirementPlan::PurchaseSchedule.earliest(as_of)
    purchases.filter_map { |purchase| purchase.schedule.settle(moments, earliest: earliest) }.flat_map { |schedule| schedule.instances(purchases_until) }
  end

  # The streams the simulation reads: each converted into the family's
  # currency at `as_of`'s rate, those with no rate left out.
  def converted_streams(as_of:)
    streams_as_of(as_of).streams
  end

  private
    def non_numeric_percents
      @non_numeric_percents ||= Set.new
    end

    def percent_inputs_are_numbers
      non_numeric_percents.each { |attribute| errors.add(:"#{attribute}_percent", :not_a_number) }
    end

    # `balances` is what each account holds, by id.
    AssetTotal = Data.define(:total, :unconverted_count, :balances)
    # `left_out`: the streams with no rate, by kind and years only.
    SimulationStreams = Data.define(:streams, :left_out, :repayments)

    # A plan runs from the reference year to the end-age year. With no years
    # to plan an empty table would read as a plan that lasts, and so would a
    # plan with no spending in any of them, which withdraws nothing.
    def plannable?(as_of)
      years_to_plan?(as_of: as_of) && retirement_spending?(as_of: as_of)
    end

    # The day a traditional plan retires on, when it falls in `year`. Nil for a
    # FIRE plan, which retires in the month the solver answers, and
    # when the plan retires in another year than its date's.
    def retirement_day_in(year)
      retirement_date if mode != "fire" && retirement_date&.year == year
    end

    def retirement_on_calendar(year)
      { retirement_year: year, retirement_month: retirement_day_in(year)&.month || 1 }
    end

    # Called only for a plannable plan, so `solve` always answers. A FIRE
    # plan that never lasts is run retiring in the last year the solver
    # tried, the last with spending to fund.
    def monte_carlo_retirement(as_of)
      return planned_retirement_year(as_of: as_of).then { |year| [ year, retirement_day_in(year) ] } unless mode == "fire"

      solution = solve(as_of: as_of)
      [ solution.retirement_year || last_spending_year(streams_as_of(as_of).streams, as_of: as_of, retirement_year: as_of.year), solution.retirement_on ]
    end

    # Two spending figures, on purpose. The contribution before retirement is
    # #projection's: income less the median month over the last 12 whole
    # months, without contributions, loan payments in. Spending after it is
    # the streams. The living-costs stream is seeded once from
    # #annual_living_costs, the figure the FI number is built from, but the
    # user can change or delete it and the FI number keeps following the last
    # 12 months' spending. The planner says so beside the streams.
    #
    # A plan with its own income has one spending figure, the streams', before
    # retirement and after it, and no contribution beside them.
    def simulation_inputs(as_of:)
      tracked = savings_projection(as_of: as_of) unless own_income?
      {
        as_of: as_of,
        current_assets: funding_total(as_of),
        accounts: simulated_accounts(as_of: as_of),
        annual_contribution: tracked ? tracked.annual_contribution : 0,
        savings: changing_savings(as_of, tracked),
        expected_annual_return: expected_annual_return,
        inflation_rate: inflation_rate,
        streams: RetirementPlan::Simulation.value_streams_on(streams_as_of(as_of).streams, as_of: as_of, inflation_rate: inflation_rate),
        birth_year: birth_year,
        end_age: end_age,
        taxes: taxes(as_of: as_of),
        health: health_costs(as_of: as_of),
        limits: contribution_limits,
        **milestone_inputs(as_of: as_of)
      }
    end

    def last_spending_year(streams, as_of:, retirement_year:)
      RetirementPlan::Timeline.last_spending_year(streams, birth_year + end_age, first_year: as_of.year,
                                                  milestones: timeline_milestones, **retirement_on_calendar(retirement_year))
    end

    def active_milestones
      # Once loaded, they may have changes to try out that aren't saved.
      milestones = custom_milestones.loaded? ? custom_milestones : custom_milestones.includes(:criteria)
      @active_milestones ||= milestones.select(&:active?)
    end

    def timeline_milestones
      @timeline_milestones ||= active_milestones.map(&:to_timeline)
    end

    # Everything beside the savings, from a simulation of the bare balances:
    # none of it depends on what the plan saves or spends.
    # What waits for a milestone is in it once `moments` has that.
    def wealth_as_of(as_of, moments = {})
      links = purchases.flat_map { |purchase| purchase.schedule.links }
      @wealth_as_of ||= {}
      @wealth_as_of[[ as_of, moments.slice(*links) ]] ||= begin
        balances, groups = balances_as_of(as_of)
        net_worth = RetirementPlan::NetWorth.new(simulation: balances, groups: groups, property_rate: property_growth_rate, own_rates: home_growth_rates,
                                                 purchases: purchase_schedules(as_of: as_of, moments: moments))
        now = net_worth.today
        # Worked out as they are asked for: a plan has hundreds of months.
        months = Hash.new { |known, at| known[at] = net_worth.beside_savings_in(*RetirementPlan::Timeline.date_of(at).values) }
        months[:today] = [ now.total - now.savings, now.debts ]
        RetirementPlan::Timeline::Wealth.new(other: ->(at) { months[at].first }, debts: ->(at) { months[at].last },
                                              settling: (->(found) { wealth_as_of(as_of, found) } if links.any?))
      end
    end

    def balances_as_of(as_of)
      @balances_as_of ||= {}
      @balances_as_of[as_of] ||= [
        RetirementPlan::Simulation.new(
          as_of: as_of, current_assets: 0, annual_contribution: 0, expected_annual_return: 0, inflation_rate: inflation_rate,
          streams: [], retirement_year: as_of.year, birth_year: birth_year, end_age: end_age
        ),
        RetirementPlan::AccountRoles.new(self, balance_sheet: user.family.balance_sheet(user: user), as_of: as_of).groups
      ]
    end

    # The last year something is bought again in.
    def purchases_until
      birth_year && end_age ? birth_year + end_age : Date.current.year
    end

    # One that follows a milestone is a single line until the timeline settles it.
    def purchase_streams(as_of)
      waiting, dated = purchases.map(&:schedule).partition(&:linked?)
      pending = waiting.map { |schedule| RetirementPlan::PurchaseSchedule::Pending.new(schedule: schedule, earliest: RetirementPlan::PurchaseSchedule.earliest(as_of), last_year: purchases_until) }

      dated.flat_map { |schedule| schedule.instances(purchases_until) }.flat_map { |schedule| schedule.streams(last_year: birth_year && end_age && birth_year + end_age) } +
        pending.map { |purchase| RetirementPlan::Simulation::Stream.new(kind: :one_off, annual_amount: 0, indexed: false, purchase: purchase) }
    end

    def clear_milestone_criteria
      RetirementPlan::MilestoneCriterion.where(milestone_id: custom_milestones.select(:id).reorder(nil)).delete_all
    end

    # Nil for a plan that saves the same every year, inflation aside, which
    # `annual_contribution` says on its own.
    def changing_savings(as_of, tracked)
      return unless tracked
      return if pay_growth_rate.zero? && !part_time? && loan_repayments(as_of: as_of).empty?

      expenses = tracked.annual_expenses
      RetirementPlan::Savings.new(
        annual_income: tracked.annual_income, annual_expenses: expenses, savings_rate: savings_rate, pay_growth_rate: pay_growth_rate,
        part_time: (RetirementPlan::Savings::PartTime.new(share: part_time_share, from: part_time_from, to: part_time_to) if part_time?),
        repayments: loan_repayments(as_of: as_of), loan_payments: [ expenses - annual_living_costs(as_of), 0 ].max
      ).then { |savings| savings if savings.changes? }
    end

    # Each stream in the family's currency. A stream with no rate into it is
    # left out and counted (see #unconverted_stream_count), as an account with
    # none is left out of the asset total.
    def streams_as_of(as_of)
      @streams_as_of ||= {}
      @streams_as_of[as_of] ||= begin
        left_out = []
        repayments = []
        converted = streams.filter_map do |stream|
          line = stream.to_simulation_stream(currency: user.family.currency, date: as_of)
          line = line.with(seeded: false) if own_income?
          line.tap do
            next unless line.repayment && line.end_year && line.end_year >= as_of.year

            repayments << RetirementPlan::Savings::Repayment.new(annual_amount: line.annual_amount, end_year: line.end_year)
          end
        rescue Money::ConversionError
          left_out << RetirementPlan::Simulation::Stream.new(kind: stream.kind, annual_amount: stream.annual_amount,
                                                             start_year: stream.start_year, end_year: stream.end_year, start_month: stream.start_month, end_month: stream.end_month,
                                                             every_years: stream.every_years, start_link: stream.start_link, end_link: stream.end_link)
          nil
        end
        converted.concat(purchase_streams(as_of))
        SimulationStreams.new(streams: converted, left_out: left_out, repayments: repayments)
      end
    end

    # What the plan's own lines come to over a year at this year's rate, after
    # tax. Work counts until the retirement the plan is set to: a FIRE plan's
    # is still to be found.
    def own_figures(as_of)
      year = as_of.year
      retirement_year = planned_retirement_year(as_of: as_of) unless mode == "fire"
      moments = RetirementPlan::Timeline::Calendar.new(milestones: timeline_milestones, **retirement_on_calendar(retirement_year), first_year: year, first_month: as_of.month,
                                                       last_year: [ year, *(birth_year + end_age if birth_year) ].max).moments
      lines = RetirementPlan::Timeline.settle(streams_as_of(as_of).streams, moments, splits_retirement: retirement_day_in(year).present?)
      lines = RetirementPlan::Simulation.value_streams_on(lines, as_of: as_of, inflation_rate: inflation_rate).select { |line| line.active_in?(year, year) && (line.one_off? || line.covers?(year, as_of.month)) }
      total = ->(kept) { kept.sum(BigDecimal("0")) { |line| line.annual_amount * (line.part_time ? line.part_time.share_in(year, as_of.month) : 1) } }

      expenses = lines.select { |line| line.kind == "expense" }
      income = lines.select { |line| line.kind == "income" }
      { annual_income: total.(income) - tax_on(income.filter_map { |line| [ line.treatment, total.([ line ]) ] if line.treatment }, as_of: as_of), annual_expenses: total.(expenses),
        annual_living_costs: total.(expenses.reject(&:repayment)) }
    end

    # Linked accounts when any the user picked can still fund the plan,
    # otherwise the default set. A deleted account takes its link with it; one
    # hidden, excluded from reports or no longer shared keeps its link but
    # leaves the eligible set, and falls back the same way rather than
    # funding the plan with nothing.
    #
    # Progress, the simulation and the milestones all measure this one total.
    def funding_total(as_of)
      funding_assets(as_of).total
    end

    def linked_funding_accounts
      # An unsaved plan has its links in memory only.
      eligible_funding_accounts.where(id: new_record? ? funding_links.map(&:account_id) : funding_links.select(:account_id))
    end

    def funding_assets(as_of)
      @funding_assets ||= {}
      @funding_assets[as_of] ||= begin
        linked = linked_funding_accounts
        linked.exists? ? asset_total(as_of, linked) : assets_as_of(as_of)
      end
    end

    def seed_living_costs(as_of)
      annual = annual_living_costs(as_of)
      return unless annual.positive?

      streams.create!(kind: "expense", source: "seeded_living_costs", indexed: true, valued_on: as_of,
                      name: I18n.t("retirement_plans.streams.seeded.living_costs"), annual_amount: annual)
    end

    # The 12 whole months before the reference date's month, for living costs
    # and the savings rate alike. The median is taken over the months in it
    # with spending (or income): a month with none is left out, not counted
    # as zero.
    def living_costs_period(as_of)
      month_start = as_of.beginning_of_month
      Period.custom(start_date: month_start - 12.months, end_date: month_start - 1.day)
    end

    def annual_living_costs(as_of)
      income_statement.median_expense(
        interval: "month", excluding_kinds: LIVING_COSTS_EXCLUDED_KINDS, period: living_costs_period(as_of)
      ).to_d * 12
    end

    # The same scope InvestmentStatement#investment_accounts uses:
    # what this user counts in their own finances. Family-wide would show a
    # member the combined balance of accounts never shared with them.
    def finance_accounts
      user.family.accounts.visible.included_in_reports.included_in_finances_for(user)
    end

    # Account scope passed explicitly, as Goal#median_monthly_expense does, so
    # the figures are this plan's user's whoever happens to be Current.
    def income_statement
      @income_statement ||= IncomeStatement.new(user.family, user: user, accounts: finance_accounts)
    end

    def assets_as_of(as_of)
      @assets_as_of ||= {}
      @assets_as_of[as_of] ||= asset_total(as_of, finance_accounts)
    end

    # `exchange_to` goes through ExchangeRate.find_or_fetch_rate, the repo-wide
    # path: with no rate stored within five days of the date it asks the
    # provider and stores the answer, so a page view can make one call and one
    # write per foreign-currency account. ConversionError is rescued only after
    # that.
    def asset_total(as_of, accounts)
      currency = user.family.currency
      balances = {}
      unconverted = 0

      latest_balances(as_of, accounts).each do |row|
        balances[row.account_id] = Money.new(row.balance, row.currency).exchange_to(currency, date: as_of).amount
      rescue Money::ConversionError
        unconverted += 1
      end

      AssetTotal.new(total: balances.values.sum(BigDecimal("0")), unconverted_count: unconverted, balances: balances)
    end

    # Each account's latest balance on or before the reference date, in the
    # account's own currency.
    def latest_balances(as_of, accounts)
      # By id rather than `merge`: the finance scope is DISTINCT, which cannot
      # sit in front of DISTINCT ON.
      Balance
        .joins(:account)
        .where(account_id: accounts.where(accountable_type: LIQUID_AND_INVESTMENT_TYPES).select(:id))
        .where("balances.date <= ?", as_of)
        .where("balances.currency = accounts.currency")
        .select("DISTINCT ON (balances.account_id) balances.account_id, balances.balance, balances.currency")
        .order("balances.account_id, balances.date DESC")
    end
end
