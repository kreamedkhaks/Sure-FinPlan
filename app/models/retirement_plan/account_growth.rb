# A plan's accounts, each on its own terms: the pool its money is in, and the
# settings behind it.
module RetirementPlan::AccountGrowth
  extend ActiveSupport::Concern

  included do
    has_many :account_settings, class_name: "RetirementPlan::AccountSetting", dependent: :destroy
    # Where what a year saves goes; the first cash account without one.
    belongs_to :savings_account, class_name: "Account", optional: true
    validate :savings_account_can_fund_it, if: :will_save_change_to_savings_account_id?
  end

  # An account's setting, or a blank one for it.
  def account_setting_for(account)
    account_settings.find_by(account_id: account.id) || RetirementPlan::AccountSetting.new(retirement_plan: self, account: account)
  end

  # Gives each account without a setting the one suggested for it, and returns
  # how many that was. A growth rate set for its type stands.
  def suggest_account_settings!
    with_lock do
      suggested = eligible_funding_accounts.where.not(id: account_settings.select(:account_id)).map do |account|
        account_setting_for(account).suggest(inflation_rate: (inflation_rate unless type_growth_rate(account)))
      end.reject(&:default?)
      suggested.each(&:save!).size
    end
  end

  # The accounts that fund the plan as a pool, with what each holds in the
  # family's currency. Nil when there are none.
  def account_pool(as_of:)
    @account_pools ||= {}
    @account_pools[as_of] ||= build_account_pool(as_of)
  end

  # The pool the plan's years are worked out on: nil while every account is on
  # the same terms, when one pot at the plan's rate gives the same answer. Not
  # so with tax, which goes by the accounts the money comes out of.
  def simulated_accounts(as_of:)
    return if birth_year.nil? || (!bracket_taxes? && !growth_by_type? && funding_settings(as_of).all?(&:default?))

    account_pool(as_of: as_of)&.then do |accounts|
      pool, balances = accounts.pool.merged(accounts.balances)
      accounts.with(pool: pool, balances: balances)
    end
  end

  private
    def build_account_pool(as_of)
      held = funding_assets(as_of).balances
      return if held.empty?

      settings = funding_settings(as_of).index_by(&:account_id)
      accounts = user.family.accounts.where(id: held.keys).includes(:accountable).order(:name, :id)
      pool = RetirementPlan::AccountPool.new(accounts.map { |account| pot_for(account, settings[account.id]) }, savings_to: savings_account_id)
      RetirementPlan::Simulation::Accounts.new(pool: pool, balances: without_overdrafts(held, pool, as_of))
    end

    def funding_settings(as_of)
      @funding_settings ||= {}
      @funding_settings[as_of] ||= account_settings.select { |setting| funding_assets(as_of).balances.key?(setting.account_id) }
    end

    # Cash with a rate, its own or its type's, holds steady while the markets
    # move.
    def pot_for(account, setting)
      suggestion = RetirementPlan::AccountSuggestion.new(account)
      terms = if setting
        { fee_rate: setting.fee_rate, penalty_rate: setting.penalty_rate, locked: setting.access.in?(%w[locked never]),
          access_year: access_year_of(setting) }
      end
      RetirementPlan::AccountPool::Pot.new(id: account.id, kind: suggestion.kind, growth_rate: setting&.growth_rate || usual_growth_rate(account),
                                             steady: suggestion.steady? && (setting&.growth_rate || type_growth_rate(account)).present?,
                                             **terms.to_h, **(bracket_taxes? ? tax_terms(account) : {}))
    end

    # One that never opens would only do so after the plan's last year.
    def access_year_of(setting)
      return if setting.access == "open" || birth_year.nil?

      birth_year + (setting.access == "never" ? end_age + 1 : setting.access_age)
    end

    # An overdraft is owed out of the other accounts, so the total stays what
    # it is without a balance below zero that would grow.
    def without_overdrafts(held, pool, as_of)
      owed = -held.values.select(&:negative?).sum(BigDecimal("0"))
      return held if owed.zero?

      balances = held.transform_values { |balance| [ balance, BigDecimal("0") ].max }
      (pool.order_in(as_of.year) | pool.pots).each do |pot|
        taken = [ balances.fetch(pot.id), owed ].min
        balances[pot.id] -= taken
        owed -= taken
      end
      balances
    end

    def savings_account_can_fund_it
      return if savings_account_id.nil? || eligible_funding_accounts.exists?(id: savings_account_id)

      errors.add(:savings_account, :invalid)
    end
end
