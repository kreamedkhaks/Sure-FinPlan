# What goes from an income into one retirement account: a share of the pay, what
# the employer adds, and the yearly limit on it.
#
# funding: "always" puts it in whatever the year leaves, with what is then
#          missing coming out of the other accounts; "income" puts in no more
#          than the year saves. The employer's part always goes in.
# limit_kind: "us" for the U.S. limit of its kind of account, "custom" for
#          `yearly_limit`, in today's money, or "none".
#
# Without an account it goes to the plan's first retirement account.
class RetirementPlan::Contribution < ApplicationRecord
  self.table_name = "retirement_plan_contributions"

  FUNDINGS = %w[always income].freeze
  LIMITS = %w[us custom none].freeze
  EMPLOYER_SUBTYPES = %w[401k roth_401k 403b 457b tsp sep_ira simple_ira workplace_pension_uk dpsp prpp super].freeze

  belongs_to :stream, class_name: "RetirementPlan::Stream", inverse_of: :contributions
  belongs_to :account, optional: true

  before_validation :drop_settings_that_do_not_apply

  validates :funding, inclusion: { in: FUNDINGS }
  validates :limit_kind, inclusion: { in: LIMITS }
  validates :own_rate, :employer_rate, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }
  validates :yearly_limit, numericality: { greater_than: 0 }, if: -> { limit_kind == "custom" }
  validate :percent_inputs_are_numbers
  # Only a new choice, so that a line can still be edited after its account
  # stops funding plans.
  validate :account_can_take_it, if: :will_save_change_to_account_id?

  # The accounts of a plan that pay can go into, those of an employer first.
  def self.accounts_for(plan)
    plan.eligible_funding_accounts.where(id: plan.funding_account_ids).includes(:accountable).order(:name, :id)
      .select { |account| RetirementPlan::AccountSuggestion.new(account).kind == :retirement }.partition { |account| employer_account?(account) }
  end

  def self.employer_account?(account)
    account.subtype.in?(EMPLOYER_SUBTYPES)
  end

  # Which of RetirementPlan::ContributionLimits::RULES an account goes by, nil
  # where there is none. A plan that names no account is taken to have a 401(k).
  def self.rule_for(account)
    account ? RetirementPlan::ContributionLimits::RULES[account.subtype] : :workplace
  end

  # Shares of pay, entered in percent.
  %i[own_rate employer_rate].each do |attribute|
    define_method(:"#{attribute}_percent") do
      percent_inputs.fetch(attribute) { public_send(attribute)&.*(100) }
    end

    define_method(:"#{attribute}_percent=") do |percent|
      parsed = percent.blank? ? BigDecimal("0") : BigDecimal(percent.to_s.strip, exception: false)
      parsed ? percent_inputs.delete(attribute) : percent_inputs[attribute] = percent
      public_send(:"#{attribute}=", parsed ? parsed / 100 : 0)
    end
  end

  def always?
    funding == "always"
  end

  # Whether it goes in before tax. Into a Roth only the employer's part does.
  def pretax?
    account.nil? || account.tax_treatment != :tax_exempt
  end

  # Whether the Roth choices have anything to act on: they are for workplace
  # plans, and for a plan that works out its tax by account.
  def roth_choices?
    self.class.rule_for(account).in?(%i[workplace 457b]) && !!stream&.retirement_plan&.bracket_taxes?
  end

  def pays_into_roth?
    roth_choices? && ((roth_employer && employer_rate.positive?) || (roth_catch_up && pretax?))
  end

  # For a stream whose `whole` is what the simulation counts of each unit of pay,
  # and `relief_rate` the tax that putting money in saves, where the plan doesn't
  # work that out itself.
  def to_simulation(whole:, relief_rate:, limit: nil)
    RetirementPlan::Simulation::Contribution.new(
      account_id: account_id, own: own_rate / whole, employer: employer_rate / whole, always: always?, pretax: pretax?, relief_rate: relief_rate,
      earner: RetirementPlan::Stream::EARNERS.index(stream.earner), rule: (self.class.rule_for(account) if limit_kind == "us"), yearly_limit: limit,
      roth_employer: roth_employer && roth_choices?, roth_catch_up: roth_catch_up && roth_choices?
    )
  end

  private
    def percent_inputs
      @percent_inputs ||= {}
    end

    def percent_inputs_are_numbers
      percent_inputs.each_key { |attribute| errors.add(:"#{attribute}_percent", :not_a_number) }
    end

    # The U.S. limits are in dollars, and only for accounts that have one.
    def drop_settings_that_do_not_apply
      self.limit_kind = "none" if limit_kind == "us" && (self.class.rule_for(account).nil? || stream&.retirement_plan&.user&.family&.currency != "USD")
      self.yearly_limit = nil unless limit_kind == "custom"
    end

    def account_can_take_it
      plan = stream&.retirement_plan
      return if account_id.nil? || plan.nil?
      return if account && plan.eligible_funding_accounts.exists?(id: account_id) && RetirementPlan::AccountSuggestion.new(account).kind == :retirement

      errors.add(:account, :invalid)
    end
end
