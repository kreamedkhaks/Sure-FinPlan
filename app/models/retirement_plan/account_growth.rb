# A plan's accounts, each on its own terms: the pool its money is in, and the
# settings behind it.
module RetirementPlan::AccountGrowth
  extend ActiveSupport::Concern

  # The part of a balance taken to be paid in, for a Roth or an investment that
  # doesn't say.
  ASSUMED_PAID_IN = BigDecimal("0.5")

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
    return if birth_year.nil?

    accounts = account_pool(as_of: as_of)
    return accounts if accounts&.pool&.targets&.any?

    accounts unless !bracket_taxes? && accounts&.pool&.pots&.all? { |pot| pot.plain?(expected_annual_return, year: as_of.year) }
  end

  # Where required withdrawals the plan doesn't spend go. Nil when none of its
  # accounts has any.
  def unspent_withdrawals_account(as_of:)
    pool = account_pool(as_of: as_of)&.pool
    return unless bracket_taxes? && pool&.pots&.any?(&:required_born)

    user.family.accounts.find_by(id: pool.reinvested_to)
  end

  private
    # `converts` when some of its money moves to a Roth on the way.
    def build_account_pool(as_of, converts: tax_strategy(as_of: as_of)&.convert || pays_into_roth?)
      held = funding_assets(as_of).balances
      return if held.empty?

      saved = funding_settings(as_of).index_by(&:account_id)
      accounts = user.family.accounts.where(id: held.keys).includes(:accountable).order(:name, :id)
      settings = accounts.index_by(&:id).transform_values do |account|
        (saved[account.id] || RetirementPlan::AccountSetting.new).tap { |setting| setting.account = account }
      end
      path = allocation
      path = nil unless birth_year && path.enabled? && path.valid?
      pots = settings.values.map { |setting| pot_for(setting, path: path, year: as_of.year) }
      opened = converts ? roths_to_open(pots) : []
      pool = RetirementPlan::AccountPool.new(pots + opened, savings_to: savings_account_id, targets: savings_targets, reinvested_to: reinvested_to(pots, held), sources: withdrawal_sources)
      balances = without_overdrafts(held.merge(opened.to_h { |pot| [ pot.id, BigDecimal("0") ] }), pool, as_of)
      paid_in = pool.pots.select(&:layered).to_h { |pot| [ pot.id, balances.fetch(pot.id) * (settings.key?(pot.id) ? paid_in_share(settings.fetch(pot.id)).clamp(0, 1) : 0) ] }
      RetirementPlan::Simulation::Accounts.new(pool: pool, balances: balances, paid_in: paid_in, strategy: tax_strategy(as_of: as_of))
    end

    def pays_into_roth?
      streams.any? { |stream| stream.kept_contributions.any?(&:pays_into_roth?) }
    end

    # The account the plan's savings go to, when the user chose one that can take
    # it, or else the brokerage account that holds the most. Nil without either,
    # for the pool to pick.
    def reinvested_to(pots, held)
      chosen = pots.find { |pot| pot.id == savings_account_id && pot.kind != :retirement }
      (chosen || pots.select(&:brokerage?).max_by { |pot| held.fetch(pot.id) })&.id
    end

    def funding_settings(as_of)
      @funding_settings ||= {}
      @funding_settings[as_of] ||= account_settings.select { |setting| funding_assets(as_of).balances.key?(setting.account_id) }
    end

    # Cash with a rate, its own or its type's, holds steady while the markets
    # move.
    def pot_for(setting, path: nil, year: nil)
      account = setting.account
      path = nil unless account.accountable_type == "Investment" && setting.growth_rate.nil?
      suggestion = setting.suggestion
      access = setting.access_terms
      owner = setting.owner&.to_sym || suggestion.owner(user: user)
      RetirementPlan::AccountPool::Pot.new(id: account.id, kind: suggestion.kind, source: suggestion.source, growth_rate: path&.in_year(year)&.growth || setting.growth_rate || usual_growth_rate(account), glide_path: path,
                                           steady: suggestion.steady? && (setting.growth_rate || type_growth_rate(account)).present?,
                                           fee_rate: setting.fee_rate, penalty_rate: access.penalty_rate, locked: access.kind.in?(%w[locked never]),
                                           **opening_of(access, owner), layered: suggestion.layered?, owner: owner,
                                           **(bracket_taxes? ? tax_terms(setting, owner) : {}))
    end

    # The month its owner reaches the age it opens at. One that never opens would
    # only do so after the plan's last year.
    def opening_of(access, owner)
      return {} if access.kind == "open" || birth_year.nil?
      return { access_year: birth_year + end_age + 1 } if access.kind == "never"

      year, month = (birth_year_of(owner) * 12 + birth_month_of(owner) - 1 + (access.age * 12).to_i).divmod(12)
      { access_year: year, access_month: month + 1 }
    end

    # January for someone who hasn't said, and with it for a partner whose year
    # isn't known, who is taken to be as old as the user.
    def birth_month_of(owner)
      (owner == :partner && partner_birth_year ? partner_birth_month : birth_month) || 1
    end

    def birth_year_of(owner)
      (partner_birth_year if owner == :partner) || birth_year
    end

    # The part of an account's balance that was paid in, as the user or Sure's
    # holdings have it.
    def paid_in_share(setting)
      account = setting.account
      return setting.paid_in / account.balance if setting.paid_in && account.balance.positive?

      setting.suggestion.layered? ? ASSUMED_PAID_IN : RetirementPlan::AccountCost.new(account, assumed: ASSUMED_PAID_IN).share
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
