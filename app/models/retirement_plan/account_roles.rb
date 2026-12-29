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

  def initialize(plan, balance_sheet:, as_of:)
    @plan = plan
    @balance_sheet = balance_sheet
    @as_of = as_of
  end

  def groups
    @groups ||= balance_sheet.account_groups.filter_map do |group|
      accounts = BalanceSheet::ClassificationGroup.counted_accounts(group.accounts)
      next if accounts.empty?

      Group.new(key: group.key, name: group.name, color: group.color, total_money: group.total_money, rows: accounts.map { |account| row_for(account) })
    end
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
    attr_reader :plan, :balance_sheet, :as_of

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
