# The part each of the user's accounts plays in their plan, grouped as in the
# accounts sidebar. Covers the accounts the user counts in their finances, the
# same ones net worth adds up.
class RetirementPlan::AccountRoles
  # `role`:
  #   :funds         its balance is part of the savings the plan draws on
  #   :switched_off  it could fund the plan, and the user chose others
  #   :repayments    a loan whose repayments the plan counts, to `until_year`
  #                  (nil runs to the end of the plan)
  #   :net_worth     counted in net worth only, where RetirementPlan::NetWorth
  #                  projects it
  Row = Data.define(:account, :role, :until_year) do
    def switchable?
      role.in?(%i[funds switched_off])
    end
  end

  Group = Data.define(:key, :name, :color, :total_money, :rows)

  # What the accounts of one group with the same role hold together. `weight`
  # is its percentage of that role's total.
  Share = Data.define(:name, :color, :money, :weight)

  # @param changed [Account, nil] one to go by as it is held in memory, unsaved,
  #   whether or not the user has it yet
  def initialize(plan, balance_sheet:, as_of:, changed: nil)
    @plan = plan
    @balance_sheet = balance_sheet
    @as_of = as_of
    @changed = changed
  end

  def groups
    @groups ||= saved_groups + [ group_of_new ].compact
  end

  # What funds the plan, by group. An overdrawn group brings the plan's total
  # down but has no share of the bar.
  def funding_shares
    shares_of(:funds)
  end

  # Counted in net worth only, by group; what is owed is negative.
  def net_worth_shares
    shares_of(:net_worth)
  end

  # Loans the plan counts through their repayments; negative, as owed.
  def repayment_shares
    shares_of(:repayments)
  end

  private
    # An account that isn't saved yet, valued in the user's currency.
    Unsaved = Data.define(:account, :converted_balance) do
      delegate_missing_to :account
      # The account's own is only worked out once it is saved.
      delegate :classification, to: :accountable
    end

    attr_reader :plan, :balance_sheet, :as_of, :changed

    def saved_groups
      @saved_groups ||= balance_sheet.account_groups.filter_map do |group|
        accounts = BalanceSheet::ClassificationGroup.counted_accounts(group.accounts)
        next if accounts.empty?

        rows = accounts.map { |account| row_for(account.id == changed&.id ? unsaved : account) }
        Group.new(key: group.key, name: group.name, color: color_of(accounts.first), total_money: group.total_money, rows: rows)
      end
    end

    def group_of_new
      return if changed.nil? || !changed.new_record?

      Group.new(key: changed.accountable_type.underscore, name: changed.accountable.display_name, color: color_of(changed),
                total_money: Money.new(unsaved.converted_balance, balance_sheet.currency), rows: [ row_for(unsaved) ])
    end

    # What can't fund the plan has the color its assets give it.
    def color_of(account)
      account.accountable_type.in?(RetirementPlan::Belonging::TYPES) ? RetirementPlan::Belonging.kind_of(account).color : account.accountable.color
    end

    def unsaved
      @unsaved ||= Unsaved.new(account: changed, converted_balance: changed.balance * rate_of(changed.currency))
    end

    # Nothing without a rate, as in the balance sheet's own totals.
    def rate_of(currency)
      return 1 if currency == balance_sheet.currency

      ExchangeRate.rates_for([ currency ], to: balance_sheet.currency, date: Date.current)[currency] || 0
    end

    def shares_of(role)
      totals = groups.filter_map do |group|
        accounts = group.rows.select { |row| row.role == role }.map(&:account)
        next if accounts.empty?

        sign = accounts.first.classification == "liability" ? -1 : 1
        [ group, accounts.sum(&:converted_balance) * sign ]
      end
      whole = totals.sum { |_, amount| [ amount, 0 ].max }

      totals.map do |group, amount|
        weight = whole.positive? ? [ amount, 0 ].max / whole.to_d * 100 : 0
        Share.new(name: group.name, color: group.color, money: Money.new(amount, balance_sheet.currency), weight: weight)
      end
    end

    def row_for(account)
      if eligible_ids.include?(account.id)
        Row.new(account:, role: funding_ids.include?(account.id) ? :funds : :switched_off, until_year: nil)
      elsif repayments.key?(account.id)
        Row.new(account:, role: :repayments, until_year: repayments[account.id])
      else
        Row.new(account:, role: :net_worth, until_year: nil)
      end
    end

    def eligible_ids
      @eligible_ids ||= plan.eligible_funding_accounts.pluck(:id).to_set
    end

    def funding_ids
      @funding_ids ||= plan.funding_account_ids.to_set
    end

    # Last year of each loan's repayments, by account id. A repayment the user
    # turned into another kind of line, or one already over, is not one.
    def repayments
      @repayments ||= plan.streams
        .select { |stream| stream.source == "seeded_loan" && stream.kind == "expense" && stream.account_id }
        .reject { |stream| stream.end_year && stream.end_year < as_of.year }
        .to_h { |stream| [ stream.account_id, stream.end_year ] }
    end
end
