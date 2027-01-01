# Something the user owns beside the savings that fund their plan, or something
# they owe, for the form that adds or changes it. It is kept as an account, so it
# counts in their net worth like any other.
class RetirementPlan::Belonging
  include ActiveModel::Model

  # What one can be. `group` is where the plan's assets list it.
  Kind = Data.define(:key, :group, :icon, :accountable_type, :subtype) do
    def initialize(key:, group:, icon:, accountable_type:, subtype: nil)
      super
    end

    def name
      I18n.t("planning.belongings.kinds.#{key}.name")
    end

    def hint
      I18n.t("planning.belongings.kinds.#{key}.hint")
    end

    def color
      COLORS.fetch(group)
    end
  end

  KINDS = [
    Kind.new(key: "home", group: :property, icon: "house", accountable_type: "Property", subtype: "single_family_home"),
    Kind.new(key: "property", group: :property, icon: "trees", accountable_type: "Property", subtype: "plot"),
    Kind.new(key: "vehicle", group: :vehicles, icon: "car-front", accountable_type: "Vehicle"),
    Kind.new(key: "valuables", group: :other, icon: "gem", accountable_type: "OtherAsset"),
    Kind.new(key: "mortgage", group: :debts, icon: "hand-coins", accountable_type: "Loan", subtype: "mortgage"),
    Kind.new(key: "loan", group: :debts, icon: "hand-coins", accountable_type: "Loan", subtype: "other"),
    Kind.new(key: "credit_card", group: :debts, icon: "credit-card", accountable_type: "CreditCard", subtype: "credit_card"),
    Kind.new(key: "other_debt", group: :debts, icon: "receipt", accountable_type: "OtherLiability")
  ].freeze
  # One color a group, the same on every page of the plan.
  COLORS = { property: "var(--color-cyan-500)", vehicles: "var(--color-yellow-500)", other: "var(--color-fuchsia-500)", debts: "var(--color-gray-500)" }.freeze
  # The kinds of account the plan's assets list. The rest can fund it.
  TYPES = KINDS.map(&:accountable_type).uniq.freeze
  VALUE_LIMIT = BigDecimal("1e12")
  YEARS = 1..50
  RATES = 0..50

  attr_reader :plan, :account, :kind, :value, :interest_rate, :years_left
  attr_accessor :repayments, :original_price, :purchased_on

  delegate :name, to: :account

  validates :original_price, numericality: { greater_than_or_equal_to: 0, less_than: VALUE_LIMIT }, allow_blank: true
  validate :check_purchase_history, if: :records_history?
  validate :name_is_given
  validate :value_is_an_amount
  validate :terms_are_numbers, if: :asks_terms?

  def self.model_name
    ActiveModel::Name.new(self, nil, "RetirementPlan::Belonging")
  end

  def self.kind(key)
    KINDS.find { |kind| kind.key == key }
  end

  def self.offered
    KINDS.group_by(&:group)
  end

  # The kind an account reads as. A property kept as land, a rental or such is
  # not a home.
  def self.kind_of(account)
    type, subtype = account.accountable_type, account.subtype
    return kind(subtype.in?(RetirementPlan::NOT_A_HOME) ? "property" : "home") if type == "Property"
    return kind(subtype.in?([ "mortgage", "home_equity" ]) ? "mortgage" : "loan") if type == "Loan"

    KINDS.find { |one| one.accountable_type == type } || kind("other_debt")
  end

  # One still to be added, unless there is an account.
  def initialize(plan:, user:, kind: nil, account: nil, **answers)
    @plan = plan
    @user = user
    @added = account.nil?
    @account = account || build_account(kind)
    @kind = kind || self.class.kind_of(@account)
    @value = @account.balance unless added?
    @repayments = "1"
    super(**answers)
  end

  # Whether it wasn't there before; so too once it is saved.
  def added?
    @added
  end

  # A connected account's balance comes from its provider, and a shared one can
  # be only to look at.
  def editable?
    added? || (account.unlinked? && AccountPolicy.new(user, account).permits?(:write))
  end

  def name=(name)
    account.name = name.to_s.strip
  end

  def value=(value)
    @value = number(value)
    account.balance = @value if @value.is_a?(Numeric)
  end

  def interest_rate=(rate)
    @interest_rate = number(rate)
  end

  def years_left=(years)
    @years_left = number(years)
  end

  delegate :subtype, to: :account

  def subtype=(subtype)
    account.subtype = subtype if subtypes.key?(subtype)
  end

  # What its account can be, where there is more than one choice.
  def subtypes
    account.accountable_type.in?(%w[Property Loan]) ? account.accountable.class::SUBTYPES : {}
  end

  # An existing loan has its terms on its own page.
  def asks_terms?
    added? && kind.accountable_type == "Loan"
  end

  def repayments?
    asks_terms? && ActiveModel::Type::Boolean.new.cast(repayments)
  end

  # Whether anything about it differs from what is saved.
  def changed?
    added? || account.changed? || account.accountable.changed?
  end

  # What a month of a new loan's repayments comes to; nil without enough to say.
  def repayment
    return @repayment if defined?(@repayment)

    set_terms
    @repayment = (plan.loan_line(account, as_of: Date.current) if repayments? && terms_known?)
  end

  # Puts it in the plan as it is held in memory, and saves nothing.
  def apply
    account.id ||= SecureRandom.uuid
    plan.streams.select { |stream| stream.account_id == account.id }.each { |stream| stream.account = account }
    line = repayment
    plan.streams.build(line).valid? if line
  end

  def save
    errors.add(:base, :not_editable) unless editable?
    return false if errors.any? || invalid?

    added? ? create : update
    errors.empty?
  end

  private
    attr_reader :user

    def build_account(kind)
      Account.new(family: user.family, name: kind.name, balance: 0, currency: user.family.currency, owner: user, accountable: kind.accountable_type.constantize.new)
        .tap { |account| account.subtype = kind.subtype if kind.subtype }
    end

    def records_history?
      added? && kind.group != :debts && (original_price.present? || purchased_on.present?)
    end

    def check_purchase_history
      errors.add(:original_price, :blank) if original_price.blank?
      date = Date.iso8601(purchased_on.to_s)
      errors.add(:purchased_on, :invalid) unless date && date > Entry.min_supported_date && date < Date.current
    rescue Date::Error
      errors.add(:purchased_on, :invalid)
    end

    def create
      set_terms
      Account.transaction do
        opening = records_history? ? Date.iso8601(purchased_on) : nil
        added = user.family.accounts.create_and_sync(
          { name: account.name, balance: value, currency: account.currency, owner: user, subtype: account.subtype,
            accountable_type: kind.accountable_type, accountable_attributes: opening ? { initial_balance: original_price } : terms }.compact,
          skip_initial_sync: true, opening_balance_date: opening
        )
        # Read again, as a loan settles its schedule before it has its account.
        @account = Account.find(added.id)
        line = plan.loan_line(account, as_of: Date.current) if repayments?
        plan.streams.create!(line) if line
      end
      account.sync_later
    end

    # On the account as it is saved: its value is written as an entry, against
    # the one before.
    def update
      kept = Account.find(account.id)
      Account.transaction do
        kept.update!(name: account.name, subtype: account.subtype)
        next if kept.balance == value

        result = kept.set_current_balance(value)
        next if result.success?

        errors.add(:value, result.error)
        raise ActiveRecord::Rollback
      end
    end

    def set_terms
      account.accountable.assign_attributes(terms) if asks_terms?
      # Its schedule is worked out from the account's balance.
      account.accountable.association(:account).target = account
    end

    def terms
      return {} unless asks_terms? && terms_known?

      { rate_type: "fixed", initial_balance: value, interest_rate: interest_rate, term_months: (years_left * 12).round, start_date: Date.current }
    end

    def terms_known?
      value.is_a?(Numeric) && value.positive? && interest_rate.is_a?(Numeric) && years_left.is_a?(Numeric) && years_left.in?(YEARS)
    end

    # Text that is no number is kept, to be shown again.
    def number(text)
      return text if text.is_a?(Numeric)

      BigDecimal(text.to_s.delete(",").strip, exception: false) || text.presence
    end

    def name_is_given
      errors.add(:name, :blank) if name.blank?
    end

    def value_is_an_amount
      return errors.add(:value, :blank) if value.nil?
      return errors.add(:value, :not_a_number) unless value.is_a?(Numeric)

      errors.add(:value, :greater_than_or_equal_to, count: 0) if value.negative? && added?
      errors.add(:value, :less_than, count: VALUE_LIMIT.to_i) if value.abs >= VALUE_LIMIT
    end

    def terms_are_numbers
      { interest_rate: RATES, years_left: YEARS }.each do |attribute, range|
        term = public_send(attribute)
        next if term.nil?
        next errors.add(attribute, :not_a_number) unless term.is_a?(Numeric)

        errors.add(attribute, :in, count: "#{range.min}–#{range.max}") unless term.in?(range)
      end
    end
end
