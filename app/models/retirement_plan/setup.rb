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

  STEPS = %w[people work taxes have income spending retirement].freeze
  # The rates and assumptions a new plan takes from the user's current one, so
  # that comparing the two compares their choices.
  ASSUMPTIONS = %w[expected_annual_return inflation_rate safe_withdrawal_rate return_volatility success_target].freeze
  # What spending can be split into, each with its usual percentage of it
  # (Consumer Expenditure Survey, 2024, without housing payments), rounded.
  CATEGORIES = { category_food: 22, category_home: 26, category_transport: 22, category_health: 6, category_fun: 12, category_other: 12 }.freeze
  # Property someone can own and still pay rent for their home.
  NOT_A_HOME = %w[investment_property second_home plot commercial agri_land].freeze
  LIMITS = { tax_rate_percent: 0..50, monthly_spending: 0..10_000_000, rent: 0..10_000_000, **CATEGORIES.transform_values { 0..10_000_000 } }.freeze

  # Average U.S. spending a month for one person and for two (Bureau of Labor
  # Statistics, Consumer Expenditure Survey, 2024), rounded.
  TYPICAL_SPENDING = 4_050
  TYPICAL_SPENDING_OF_TWO = 6_700
  TYPICAL_TAX_ON_PAY = 22
  TYPICAL_TAX_IN_RETIREMENT = 10
  # Social Security and Medicare, which pay owes and other income does not.
  PAYROLL_TAX_PERCENT = BigDecimal("7.65")

  MAX_CHILDREN = 6
  # The age a child's milestone marks, when most have finished studying.
  GROWN_AGE = 22

  Child = Struct.new(:name, :birth_year)
  # A dated milestone the plan gets when it is saved.
  Moment = Data.define(:name, :icon, :year)

  attr_reader :user, :as_of, :you, :partner, :children

  LIMITS.each_key { |name| attribute name, :decimal }
  # Two letters, for the tax estimate only; the plan keeps the rate.
  attribute :state, :string
  attribute :with_partner, :boolean, default: false
  attribute :married, :boolean, default: true
  # Spending given by category rather than as one number.
  attribute :split_spending, :boolean, default: false

  # Leaves every expense out of the plan, for the screens before the one that
  # asks about them. Never set on a plan that is saved.
  attr_accessor :before_spending

  # Which accounts fund the plan, as switches send them: "0" or "1" by id.
  attr_accessor :accounts

  validates :state, inclusion: { in: ->(_) { RetirementPlan::IncomeTax.states.map(&:last) } }, allow_blank: true
  validate :people_are_valid
  validate :plan_is_valid

  def initialize(user:, as_of:, you: {}, partner: {}, children: [], **attributes)
    @user = user
    @as_of = as_of
    @you = Person.new("you", setup: self, **you, name: user.first_name, birth_year: base.birth_year || you[:birth_year])
    @partner = Person.new("partner", setup: self, **partner)
    @children = clean_children(children)
    super(**attributes)
  end

  # What the plan calls the line one of the spending answers makes.
  def self.line_name(answer)
    answer == :monthly_spending ? I18n.t("retirement_plans.streams.seeded.living_costs") : I18n.t("planning.setups.fields.#{answer}.label")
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

  # The answer, or what stands in for it.
  def figure(name)
    (public_send(name) || estimate(name) || 0).clamp(LIMITS.fetch(name))
  end

  # What a blank answer counts as; nil when there is nothing to go by.
  def estimate(name)
    case name
    when :tax_rate_percent then anyone_works? ? tax_on_pay : TYPICAL_TAX_IN_RETIREMENT
    when :monthly_spending then spending_besides_rent
    when :rent then 0
    when *CATEGORIES.keys then share_of_spending(name)
    end
  end

  # What the spending screen adds up to a month, before rent.
  def spending_total
    split_spending ? CATEGORIES.keys.sum { |name| figure(name) } : figure(:monthly_spending)
  end

  # Rent is only asked of someone whose home is not among their accounts.
  def owns_home?
    return @owns_home if defined?(@owns_home)

    @owns_home = base.homes.any? { |account| NOT_A_HOME.exclude?(account.subtype) }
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

  # What a blank spending answer is based on; nil when there is nothing.
  def spending_basis
    return :main_plan if filled_in? && monthly_spending
    return :current if usual_spending

    :average if typical_spending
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
      base.update!(birth_year: you.birth_year) if base.persisted? && base.birth_year.nil?
      plan.save!
      save_moments
    end
    true
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, :taken)
    false
  end

  private
    def typical_spending
      (with_partner ? TYPICAL_SPENDING_OF_TWO : TYPICAL_SPENDING) if in_dollars?
    end

    # Rounded to tens, with the last taking what is left, so that splitting a
    # number does not change it.
    def share_of_spending(name)
      total = figure(:monthly_spending)
      *others, last = CATEGORIES.keys
      return total - others.sum { |other| share_of_spending(other) } if name == last

      (total * CATEGORIES.fetch(name) / 100).round(-1)
    end

    # What people usually spend has their rent in it, so rent given on its own
    # comes out of an estimate.
    def spending_besides_rent
      usual = usual_spending || typical_spending
      usual && [ usual - rent_to_pay, 0 ].max
    end

    def rent_to_pay
      owns_home? ? 0 : figure(:rent)
    end

    def usual_spending
      return @usual_spending if defined?(@usual_spending)

      monthly = (base.living_costs_to_start_from(as_of: as_of) / 12).round
      @usual_spending = (monthly if monthly.positive?)
    end

    # One rate for everyone's pay: together for a married couple, otherwise
    # each on their own.
    def tax_on_pay
      earners = people.select { |person| person.pay.positive? }
      return TYPICAL_TAX_ON_PAY if earners.empty? || !in_dollars?

      pays = earners.map { |person| [ person.pay, person.untaxed_pay ] }
      joint = with_partner && married
      RetirementPlan::IncomeTax.new(pays, state: state, joint: joint).percent.clamp(LIMITS[:tax_rate_percent])
    end

    def build_plan
      plan = RetirementPlan.new(
        user: user, name: (free_name unless first_plan?), main: first_plan?, own_income: true, streams_seeded_on: as_of,
        **base.attributes.slice(*ASSUMPTIONS), birth_year: you.birth_year, **household, **span
      )
      funding_ids.each { |id| plan.funding_links.build(account_id: id) }
      [ *people.flat_map(&:income_lines), *(before_spending ? [] : [ *spending_lines, *loans ]) ].each { |line| plan.streams.build(**line, valued_on: as_of) }
      plan.streams.each(&:valid?)
      plan
    end

    def household
      { partner_name: (partner.name.presence if with_partner), partner_birth_year: (partner.birth_year if with_partner), children: children }
    end

    def span
      return {} unless people.all?(&:birth_year)

      { end_age: last_year - you.birth_year, retirement_date: Date.new(you.stop_year, 1, 1) }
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
      amounts = split_spending ? CATEGORIES.keys.index_with { |name| figure(name) } : { monthly_spending: figure(:monthly_spending) }

      { rent: rent_to_pay, **amounts }.select { |_, amount| amount.positive? }.map do |name, amount|
        { kind: "expense", name: self.class.line_name(name), amount: amount.to_s, amount_period: "month" }
      end
    end

    # A slot of the form nobody filled in has no year of birth.
    def clean_children(children)
      years = (as_of.year - 100)..(as_of.year + 1)
      rows = children.respond_to?(:values) ? children.values : children
      rows.map(&:symbolize_keys).select { |child| child[:birth_year].to_i.in?(years) }.first(MAX_CHILDREN)
        .map { |child| { "name" => child[:name].to_s.strip.first(RetirementPlan::PERSON_NAME_LIMIT).presence, "birth_year" => child[:birth_year].to_i } }
    end

    def partner_stops
      return unless with_partner && partner.birth_year && plan.streams.any? { |line| line.earner == "partner" && line.work? }

      name = partner.name.presence || I18n.t("planning.setups.partner")
      Moment.new(name: I18n.t("planning.setups.moments.stops", name: name), icon: "sun", year: partner.stop_year)
    end

    def grown(child)
      name = child["name"] || I18n.t("planning.setups.child")
      Moment.new(name: I18n.t("planning.setups.moments.grown", name: name, age: GROWN_AGE), icon: "graduation-cap", year: child["birth_year"] + GROWN_AGE)
    end

    # A partner's pay follows their milestone, so moving that moves the pay.
    def save_moments
      stops = partner_stops
      moments.each do |moment|
        milestone = plan.custom_milestones.new(name: moment.name, icon: moment.icon, preset: "custom")
        milestone.criteria.build(subject: "year", operator: "in", year: moment.year)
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
