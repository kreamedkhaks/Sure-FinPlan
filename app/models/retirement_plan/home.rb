# One property as a plan treats it, for the form that sets it: what it grows by
# and what owning it costs a month. The growth is kept as the account's setting,
# and each cost as an expense of the plan.
class RetirementPlan::Home
  include ActiveModel::Model

  COSTS = RetirementPlan::HomeCosts::KINDS
  COST_LIMIT = 10_000_000

  attr_reader :plan, :account, :as_of, :setting

  validate :setting_is_valid
  validate :costs_are_amounts

  delegate :growth_rate_percent, :growth_rate_percent=, to: :setting

  def self.model_name
    ActiveModel::Name.new(self, nil, "RetirementPlan::Home")
  end

  def initialize(plan:, account:, as_of:, **answers)
    @plan = plan
    @account = account
    @as_of = as_of
    @setting = plan.account_setting_for(account)
    @entered = {}
    super(**answers)
  end

  COSTS.each do |cost|
    define_method(cost) { @entered.fetch(cost) { starting_amount(cost) } }
    define_method(:"#{cost}=") { |amount| @entered[cost] = amount.to_s.strip }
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

  # The mortgage repayments the plan counts beside these costs.
  def repayments
    plan.streams.select { |stream| stream.repayment? && stream.account&.accountable.try(:subtype).in?(%w[mortgage home_equity]) }
  end

  # What it grows by without a rate of its own.
  def usual_growth_rate
    plan.property_growth_rate || plan.inflation_rate
  end

  # What a cost comes to a year, against the home's value.
  def share_of_value(cost)
    amount = parsed(public_send(cost))
    amount * 12 / account.balance if amount&.positive? && account.balance.positive?
  end

  def save
    return false if invalid?

    plan.transaction do
      save_growth
      # First, as a line taken out may be the one that is saved again.
      plan.streams.where(id: replaceable.map(&:id) & Array(replaced_ids)).destroy_all
      COSTS.each { |cost| save_cost(cost) }
    end
    true
  end

  private
    def costs
      @costs ||= plan.streams.select { |stream| stream.home_cost && stream.account_id == account.id }.index_by(&:home_cost)
    end

    # What the plan has, or for a home without any costs in it yet what they
    # usually are.
    def starting_amount(cost)
      return (costs[cost]&.annual_amount&./(12))&.round(2) if costed?

      replaced_amounts[cost] || suggested[cost]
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
        if account.subtype.in?(RetirementPlan::NOT_A_HOME) then {}
        elsif plan.own_income? then usual
        else plan.costs_through_mortgage(as_of: as_of, usual: usual)
        end
      end
    end

    def save_growth
      setting.growth_rate.nil? ? (setting.destroy! if setting.persisted?) : setting.save!
    end

    def save_cost(cost)
      stream = costs[cost]
      amount = parsed(public_send(cost))
      return stream&.destroy! unless amount&.positive?
      # Saved as it was shown, it keeps its cents and the day it was entered.
      return if stream && amount == starting_amount(cost)

      stream ||= plan.streams.new(kind: "expense", source: "seeded_home", home_cost: cost, account: account, currency: account.currency,
                                  name: RetirementPlan::HomeCosts.name_of(cost))
      stream.update!(amount: amount.to_s, amount_period: "month")
    end

    def parsed(amount)
      BigDecimal(amount.to_s, exception: false)
    end

    def costs_are_amounts
      COSTS.each do |cost|
        next if public_send(cost).blank?

        amount = parsed(public_send(cost))
        errors.add(cost, :not_a_number) if amount.nil?
        errors.add(cost, :in, count: "0–#{COST_LIMIT}") if amount && !amount.between?(0, COST_LIMIT)
      end
    end

    def setting_is_valid
      return if setting.valid?

      setting.errors.each { |error| errors.add(error.attribute == :growth_rate ? :growth_rate_percent : error.attribute, error.message) }
    end
end
