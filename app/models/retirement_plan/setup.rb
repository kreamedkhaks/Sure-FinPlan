# A new plan put together from a few answers: who it is for, what comes in and
# goes out, and when they stop. Balances and the plan's rates come from what
# Sure already has; income never does.
#
# Only years of birth have to be answered. Any other answer left blank falls
# back to an estimate, and one out of range is brought into it, so there is
# always a plan to show. Builds the plan without saving it.
class RetirementPlan::Setup
  include ActiveModel::Model
  include ActiveModel::Attributes

  STEPS = %w[people work taxes have growth income spending retirement].freeze
  # What a new plan takes from the user's current one without asking, so that
  # comparing the two compares their choices.
  ASSUMPTIONS = %w[safe_withdrawal_rate return_volatility success_target].freeze
  # What each type of account grows by a year, and prices rise by, in percent
  # and before inflation, until the user says otherwise.
  STARTING_RATES = {
    inflation_percent: 3, brokerage_growth_percent: 7, retirement_growth_percent: 7, savings_growth_percent: 3,
    cash_growth_percent: BigDecimal("0.1"), crypto_growth_percent: 0, property_growth_percent: 3
  }.freeze
  LOCAL_RATE_LIMIT = 10
  LIMITS = { tax_rate_percent: 0..50, **STARTING_RATES.transform_values { 0..50 } }.freeze
  EXPENSE_LIMIT = 0..10_000_000

  TYPICAL_TAX_ON_PAY = 22
  TYPICAL_TAX_IN_RETIREMENT = 10
  # Social Security and Medicare, which pay owes and other income does not.
  PAYROLL_TAX_PERCENT = BigDecimal("7.65")

  MAX_CHILDREN = 6
  # The age a child's milestone marks, when most have finished studying.
  GROWN_AGE = 22

  Child = Struct.new(:name, :birth_year, :birth_month)
  # A dated milestone the plan gets when it is saved.
  Moment = Data.define(:name, :icon, :year, :month)

  attr_reader :user, :as_of, :you, :partner, :children

  LIMITS.each_key { |name| attribute name, :decimal }
  # Where they live, for tax: a state's two letters, and a key of
  # RetirementPlan::Taxes::Tables.places with the rate of one not among them.
  attribute :state, :string
  attribute :place, :string
  attribute :local_rate_percent, :decimal
  attribute :with_partner, :boolean, default: false
  attribute :married, :boolean, default: true

  # Leaves every expense out of the plan, for the screens before the one that
  # asks about them. Never set on a plan that is saved.
  attr_accessor :before_spending

  # Which accounts fund the plan, as switches send them: "0" or "1" by id.
  attr_accessor :accounts

  # A month of each expense by the key of its line; blank counts as the line's
  # estimate.
  attr_writer :expenses

  validates :state, inclusion: { in: ->(_) { RetirementPlan::Taxes::Tables.states.map(&:last) } }, allow_blank: true
  validate :people_are_valid
  validate :plan_is_valid

  def initialize(user:, as_of:, you: {}, partner: {}, children: [], **attributes)
    @user = user
    @as_of = as_of
    @you = Person.new("you", setup: self, **you, name: user.first_name, birth_year: you[:birth_year] || base.birth_year, birth_month: you.fetch(:birth_month) { base.birth_month })
    @partner = Person.new("partner", setup: self, **partner)
    @children = clean_children(children)
    super(**attributes)
  end

  # What a new setup starts from: for a later plan, what the user's main one
  # says.
  def self.start(user:, as_of:)
    new(user: user, as_of: as_of, **CarriedOver.new(RetirementPlan.for(user)).answers)
  end

  # The plan this one takes its assumptions from: the main one, unsaved when
  # the user has none yet.
  def base
    @base ||= RetirementPlan.for(user)
  end

  def first_plan?
    base.new_record?
  end

  # Whether the screens come filled in from the user's main plan.
  def filled_in?
    base.persisted? && base.own_income?
  end

  def people
    with_partner ? [ you, partner ] : [ you ]
  end

  def anyone_works?
    people.any?(&:works?)
  end

  # Whether there are typical figures and tax tables to go by.
  def in_dollars?
    user.family.currency == "USD"
  end

  # Whether the plan works its tax out from the brackets: unless they gave a
  # rate of their own.
  def tax_by_bracket?
    in_dollars? && tax_rate_percent.nil?
  end

  # The answer, or what stands in for it.
  def figure(name)
    (public_send(name) || estimate(name) || 0).clamp(LIMITS.fetch(name))
  end

  # What a blank answer counts as; nil when there is nothing to go by.
  def estimate(name)
    name == :tax_rate_percent ? usual_tax : STARTING_RATES[name]
  end

  # What a rate leaves once prices have risen, in percent.
  def real_growth(name)
    ((100 + figure(name).to_d) / (100 + figure(:inflation_percent).to_d) - 1) * 100
  end

  # The types of account the user has, which the growth screen puts first.
  def held_types
    @held_types ||= account_groups.flat_map(&:rows).filter_map { |row| RetirementPlan::TypeGrowth.type_of(row.account) }.uniq
  end

  delegate :lines, :basis, :budget, to: :starting_expenses, prefix: :expense

  # What was answered for one of the expense lines; nil when it was left blank.
  def expense_answer(line)
    ActiveModel::Type::Decimal.new.cast((@expenses || {})[line.key.to_sym].presence)
  end

  def expense_figure(line)
    (expense_answer(line) || line.estimate || 0).clamp(EXPENSE_LIMIT)
  end

  # What the spending screen adds up to a month.
  def spending_total
    expense_lines.sum { |line| expense_figure(line) }
  end

  # Everyone the plan's spending covers.
  def household_size
    people.size + children.count { |child| child["birth_year"] + GROWN_AGE > as_of.year }
  end

  # Someone without a home among their accounts pays rent.
  def owns_home?
    home.present?
  end

  # The home they live in, whose costs the plan starts with.
  def home
    return @home if defined?(@home)

    @home = base.own_homes.first
  end

  # The tax rate asked for is on pay. Other income owes no payroll tax.
  def tax_on_other_income
    anyone_works? ? [ figure(:tax_rate_percent) - PAYROLL_TAX_PERCENT, 0 ].max : figure(:tax_rate_percent)
  end

  def account_groups
    RetirementPlan::AccountRoles.new(plan, balance_sheet: user.family.balance_sheet(user: user), as_of: as_of).groups
  end

  def loans
    @loans ||= base.loan_lines(as_of: as_of)
  end

  # The plan so far, year by year; nil when there is nothing to project.
  def simulation
    @simulation ||= plan.simulation(as_of: as_of, without_spending: before_spending)
  end

  # What the plan's income and spending come to this year.
  def projection
    plan.projection(as_of: as_of)
  end

  def plan
    @plan ||= build_plan
  end

  # The plan runs for as long as any of them needs it.
  def last_year
    [ people.select(&:birth_year).map(&:end_year).max, you.birth_year + RetirementPlan::END_AGES.end ].min
  end

  # When a partner stops working and when each child is grown.
  def moments
    [ partner_stops, *children.map { |child| grown(child) } ].compact.select { |moment| moment.year > as_of.year }
  end

  def save
    base.convert_assets(as_of: as_of)
    return false if invalid?

    RetirementPlan.transaction do
      # The same person in every plan, so a date put right is put right in all.
      born = { birth_year: you.birth_year, birth_month: you.birth_month }
      user.retirement_plans.where("(birth_year, birth_month) IS DISTINCT FROM (:birth_year, :birth_month)", born).each { |other| other.update!(born) }
      plan.save!
      save_moments
    end
    true
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, :taken)
    false
  end

  private
    def starting_expenses
      @starting_expenses ||= Expenses.new(self)
    end

    # What the brackets come to this year as one rate: on everyone's pay, or on
    # what else comes in when nobody works.
    def usual_tax
      return anyone_works? ? TYPICAL_TAX_ON_PAY : TYPICAL_TAX_IN_RETIREMENT unless in_dollars?

      incomes = people.map(&:taxed_income)
      taxed = incomes.sum { |one| one.total - one.untaxed_pay }
      return anyone_works? && incomes.sum(&:total).zero? ? TYPICAL_TAX_ON_PAY : 0 unless taxed.positive?

      taxes = RetirementPlan::Taxes.new(birth_years: people.map { |person| person.birth_year || as_of.year - RetirementPlan::BracketTaxes::ASSUMED_AGE },
                                        state: state, joint: joint?, place: place, local_rate: local_rate)
      (taxes.bill(as_of.year, RetirementPlan::Taxes::Income.new(people: incomes)).total / taxed.to_d * 100).round(1).clamp(LIMITS[:tax_rate_percent])
    end

    def joint?
      (with_partner && married) || false
    end

    def local_rate
      local_rate_percent&.clamp(0, LOCAL_RATE_LIMIT)&./(100)
    end

    def tax_home
      { tax_by_bracket: tax_by_bracket?, tax_joint: joint?, tax_state: state, tax_place: place, tax_local_rate: local_rate }
    end

    def build_plan
      plan = RetirementPlan.new(
        user: user, name: (free_name unless first_plan?), main: first_plan?, own_income: true, streams_seeded_on: as_of,
        **base.attributes.slice(*ASSUMPTIONS), birth_year: you.birth_year, birth_month: you.birth_month, **household, **span, **tax_home, **rates
      )
      funding_ids.each { |id| plan.funding_links.build(account_id: id) }
      [ *people.flat_map(&:income_lines), *(before_spending ? [] : [ *spending_lines, *loans ]) ].each { |line| plan.streams.build(**line, valued_on: as_of) }
      plan.streams.each(&:valid?)
      plan
    end

    def rates
      stored = RetirementPlan::TypeGrowth::STORED.to_h { |type| [ :"#{type}_growth_rate_percent", figure(:"#{type}_growth_percent") ] }
      { inflation_rate_percent: figure(:inflation_percent), expected_annual_return_percent: figure(:brokerage_growth_percent), **stored }
    end

    def household
      { partner_name: (partner.name.presence if with_partner), partner_birth_year: (partner.birth_year if with_partner),
        partner_birth_month: (partner.birth_month if with_partner), children: children }
    end

    def span
      return {} unless people.all?(&:birth_year)

      { end_age: last_year - you.birth_year, retirement_date: you.stop_date }
    end

    def free_name
      taken = user.retirement_plans.pluck(:name)
      (2..).lazy.map { |number| I18n.t("planning.setups.plan_name", number: number) }.find { |name| taken.exclude?(name) }
    end

    # None when every account is in, so that the plan takes in later ones too.
    # The same goes with every switch off: a plan has to draw on something.
    def funding_ids
      eligible = base.eligible_funding_accounts.pluck(:id)
      chosen = accounts ? eligible.reject { |id| accounts[id].to_s == "0" } : base.funding_account_ids
      (eligible - chosen).empty? ? [] : chosen
    end

    def spending_lines
      expense_lines.select { |line| expense_figure(line).positive? }.map do |line|
        { kind: "expense", name: line.name, amount: expense_figure(line).to_s, amount_period: "month", **home_line(line) }
      end
    end

    # An estimate left as it is stays a share of the home's value; an amount
    # they typed is theirs.
    def home_line(line)
      return {} unless line.home_cost

      { source: "seeded_home", home_cost: line.home_cost, account: line.account, home_rate: (line.home_rate unless expense_answer(line)) }
    end

    # A slot of the form nobody filled in has no year of birth.
    def clean_children(children)
      years = (as_of.year - 100)..(as_of.year + 1)
      rows = children.respond_to?(:values) ? children.values : children
      rows.map(&:symbolize_keys).select { |child| child[:birth_year].to_i.in?(years) }.first(MAX_CHILDREN)
        .map { |child| { "name" => child[:name].to_s.strip.first(RetirementPlan::PERSON_NAME_LIMIT).presence, "birth_year" => child[:birth_year].to_i,
                         "birth_month" => (child[:birth_month].to_i if child[:birth_month].to_i.in?(1..12)) }.compact }
    end

    def partner_stops
      return unless with_partner && partner.birth_year && plan.streams.any? { |line| line.earner == "partner" && line.work? }

      name = partner.name.presence || I18n.t("planning.setups.partner")
      Moment.new(name: I18n.t("planning.setups.moments.stops", name: name), icon: "sun", year: partner.stop_year, month: partner.birth_month)
    end

    def grown(child)
      name = child["name"] || I18n.t("planning.setups.child")
      Moment.new(name: I18n.t("planning.setups.moments.grown", name: name, age: GROWN_AGE), icon: "graduation-cap", year: child["birth_year"] + GROWN_AGE, month: child["birth_month"])
    end

    # A partner's pay follows their milestone, so moving that moves the pay.
    def save_moments
      stops = partner_stops
      moments.each do |moment|
        milestone = plan.custom_milestones.new(name: moment.name, icon: moment.icon, preset: "custom")
        milestone.criteria.build(subject: "year", operator: "in", year: moment.year, month: moment.month)
        milestone.save!
        next unless moment == stops

        plan.streams.select { |line| line.earner == "partner" && line.work? }.each { |line| line.update!(end_anchor: milestone.id) }
      end
    end

    def people_are_valid
      people.reject(&:valid?).each do |person|
        person.errors.each { |error| errors.add(:base, :person, name: I18n.t("planning.setups.#{person.earner}"), problem: error.full_message) }
      end
    end

    def plan_is_valid
      return if errors.any? || plan.valid?

      problems = plan.errors.reject { |error| error.attribute == :streams }.map(&:full_message) + plan.streams.flat_map { |line| line.errors.full_messages }
      errors.add(:base, :invalid_plan, problems: problems.uniq.to_sentence)
    end
end
