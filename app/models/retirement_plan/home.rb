# One property as a plan treats it, for the form that sets it: what it grows by
# and what owning it costs a month. The growth is kept as the account's setting,
# and each cost as an expense of the plan.
class RetirementPlan::Home
  include ActiveModel::Model

  COSTS = RetirementPlan::HomeCosts::KINDS
  # A cost is a percent of the home's value a year, or an amount a month.
  UNITS = %w[percent money].freeze
  LIMITS = { "percent" => 100, "money" => 10_000_000 }.freeze

  attr_reader :plan, :account, :as_of, :setting

  validate :setting_is_valid
  validate :value_is_valid
  validate :costs_are_amounts

  delegate :growth_rate_percent, :growth_rate_percent=, to: :setting
  delegate :value, :value=, to: :belonging

  def self.model_name
    ActiveModel::Name.new(self, nil, "RetirementPlan::Home")
  end

  # What it is and what it is worth, which it has beside the plan.
  attr_reader :belonging

  def initialize(plan:, account:, as_of:, **answers)
    @plan = plan
    @belonging = RetirementPlan::Belonging.new(plan: plan, user: plan.user, account: account)
    @account = account
    @as_of = as_of
    @setting = plan.account_setting_for(account)
    @entered = {}
    @units = {}
    super(**answers)
  end

  COSTS.each do |cost|
    define_method(cost) { @entered.fetch(cost) { starting_amount(cost) } }
    define_method(:"#{cost}=") { |amount| @entered[cost] = amount.to_s.strip }
    define_method(:"#{cost}_unit") { percentable? ? @units.fetch(cost) { starting_unit(cost) } : "money" }
    define_method(:"#{cost}_unit=") { |unit| @units[cost] = unit if unit.in?(UNITS) }
  end

  # The expenses to take out because these costs count them, by id.
  attr_writer :replaced_ids

  # Unless said otherwise, the ones whose cost has an amount to take over.
  def replaced_ids
    @replaced_ids || (costed? ? [] : replaceable.select { |stream| starting_amount(cost_of(stream)) }.map(&:id))
  end

  # Whether any of its costs are in the plan.
  def costed?
    costs.any?
  end

  # The plan's other expenses that look like a cost of a home, for as long as
  # the plan runs, as these are.
  def replaceable
    @replaceable ||= plan.streams.select { |stream| stream.kind == "expense" && stream.source == "manual" && lasting?(stream) && cost_of(stream) }
  end

  # The ones among them to take out.
  def replaced
    replaceable.select { |stream| stream.id.in?(Array(replaced_ids)) }
  end

  # The mortgage repayments the plan counts beside these costs.
  def repayments
    plan.streams.select { |stream| stream.repayment? && stream.account&.accountable.try(:subtype).in?(%w[mortgage home_equity]) }
  end

  # What it grows by without a rate of its own.
  def usual_growth_rate
    plan.property_growth_rate || plan.inflation_rate
  end

  # Whether the home has a value to take a percent of.
  def percentable?
    account.balance.positive?
  end

  # What a cost comes to a year, against the home's value; nil without one.
  def share_of_value(cost)
    amount = parsed(public_send(cost))
    return unless amount&.positive? && percentable?

    percent?(cost) ? amount / 100 : amount * 12 / account.balance
  end

  # What a cost comes to a month; nil without one.
  def month_of(cost)
    amount = parsed(public_send(cost))
    return unless amount&.positive?

    percent?(cost) ? account.balance * amount / 1200 : amount
  end

  # What all of them come to a year, in the home's currency.
  def yearly_costs
    COSTS.sum(BigDecimal("0")) { |cost| month_of(cost).to_d } * 12
  end

  def percent?(cost)
    public_send(:"#{cost}_unit") == "percent"
  end

  # Puts it in the plan as it is held in memory, and saves nothing.
  def apply
    belonging.apply
    kept = plan.streams.to_a - costs.values - replaced
    lines = COSTS.filter_map { |cost| line_for(cost) }.each(&:valid?)
    plan.streams.target.replace(kept | lines)
    plan.assume_home_growth(account.id, setting.growth_rate)
  end

  def save
    return false if invalid? || !save_value

    plan.transaction do
      save_growth
      # First, as a line taken out may be the one that is saved again.
      plan.streams.where(id: replaced.map(&:id)).destroy_all
      COSTS.each { |cost| save_cost(cost) }
    end
    true
  end

  private
    def costs
      @costs ||= plan.streams.select { |stream| stream.home_cost && stream.account_id == account.id }.index_by(&:home_cost)
    end

    # What the plan has, or for a home without any costs in it yet what they
    # usually are: a percent of its value, unless it is an amount of the user's.
    def starting_amount(cost)
      if costed?
        costs[cost]&.then { |stream| stream.home_rate ? stream.home_rate * 100 : (stream.annual_amount / 12).round(2) }
      else
        replaced_amounts[cost] || suggested[cost]
      end
    end

    def starting_unit(cost)
      an_amount = costed? ? costs[cost] && costs[cost].home_rate.nil? : replaced_amounts.key?(cost)
      an_amount ? "money" : "percent"
    end

    # A month of what the user already has for each cost, before any estimate.
    # The setup's one line for a home is for all of them, so for none alone.
    def replaced_amounts
      @replaced_amounts ||= replaceable
        .reject { |stream| stream.name == I18n.t("planning.setups.expenses.home_upkeep.label") || stream.currency != account.currency }
        .group_by { |stream| cost_of(stream) }.transform_values { |streams| (streams.sum(&:annual_amount) / 12).round(2) }
    end

    def cost_of(stream)
      RetirementPlan::HomeCosts.named(stream.name)
    end

    def lasting?(stream)
      [ stream.start_year, stream.end_year, stream.start_anchor, stream.end_anchor ].none?
    end

    # Tracked spending has everything but what goes through the mortgage. Other
    # property is not suggested costs: land has few, and a rental's come with rent.
    def suggested
      @suggested ||= begin
        usual = RetirementPlan::HomeCosts.usual(value: account.balance, currency: account.currency, state: plan.tax_state)
        amounts = if account.subtype.in?(RetirementPlan::NOT_A_HOME) then {}
        elsif plan.own_income? then usual
        else plan.costs_through_mortgage(as_of: as_of, usual: usual)
        end
        amounts.transform_values { |amount| RetirementPlan::HomeCosts.rate_of(amount, value: account.balance)&.*(100) }
      end
    end

    def save_value
      return true unless belonging.changed?
      return true if belonging.save

      take_errors_of(belonging)
      false
    end

    def save_growth
      setting.growth_rate.nil? ? (setting.destroy! if setting.persisted?) : setting.save!
    end

    def save_cost(cost)
      return if as_shown?(cost)

      line = line_for(cost)
      line ? line.save! : costs[cost]&.destroy!
    end

    # The expense a cost is in the plan as, with what was entered; nil for none.
    def line_for(cost)
      amount = parsed(public_send(cost))
      return unless amount&.positive?
      return costs[cost] if as_shown?(cost)

      stream = costs[cost] || plan.streams.new(kind: "expense", source: "seeded_home", home_cost: cost, account: account, currency: account.currency,
                                               name: RetirementPlan::HomeCosts.name_of(cost))
      stream.tap { |line| line.assign_attributes(home_rate: (amount / 100 if percent?(cost)), amount: month_of(cost).round(2).to_s, amount_period: "month") }
    end

    # Left as it was shown, it keeps its cents and the day it was entered.
    def as_shown?(cost)
      stream = costs[cost]
      stream.present? && parsed(public_send(cost)) == starting_amount(cost) && percent?(cost) == stream.home_rate.present?
    end

    def parsed(amount)
      BigDecimal(amount.to_s, exception: false)
    end

    def costs_are_amounts
      COSTS.each do |cost|
        next if public_send(cost).blank?

        amount = parsed(public_send(cost))
        errors.add(cost, :not_a_number) if amount.nil?
        limit = LIMITS.fetch(public_send(:"#{cost}_unit"))
        errors.add(cost, :in, count: "0–#{limit}") if amount && !amount.between?(0, limit)
      end
    end

    def setting_is_valid
      return if setting.valid?

      setting.errors.each { |error| errors.add(error.attribute == :growth_rate ? :growth_rate_percent : error.attribute, error.message) }
    end

    def value_is_valid
      take_errors_of(belonging) if belonging.invalid?
    end

    def take_errors_of(record)
      record.errors.each { |error| errors.add(error.attribute, error.message) }
    end
end
