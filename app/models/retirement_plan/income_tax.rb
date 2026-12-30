# A rough share of people's pay that goes to U.S. income and payroll tax, as if
# the pay were all they earned. For a starting figure a user can change.
class RetirementPlan::IncomeTax
  TABLES = Rails.application.config_for(:us_income_tax)

  # The employee's part of Social Security, up to the most pay it counts, and
  # of Medicare.
  SOCIAL_SECURITY_RATE = BigDecimal("0.062")
  MEDICARE_RATE = BigDecimal("0.0145")

  class << self
    def states
      TABLES[:states].map { |code, state| [ state[:name], code.to_s ] }
    end

    def state?(code)
      code.present? && TABLES[:states].key?(code.to_sym)
    end
  end

  # `pays` is each person's pay, and the part of it put into a workplace plan
  # before tax. A nil state leaves state tax out. A couple who file jointly are
  # taxed on the two together, and anyone else on their own.
  def initialize(pays, state: nil, joint: false)
    @pays = pays.map { |pay, untaxed| [ pay.to_d, untaxed.to_d ] }
    @joint = joint
    filing = joint ? :joint : :single
    @tables = [ TABLES[:federal].fetch(filing), (TABLES[:states][state.to_sym]&.dig(filing) if state.present?) ].compact
  end

  # In percent, of the pay left after what goes into the workplace plan, which
  # is the part a plan's tax rate is on.
  def percent
    left = @pays.map { |pay, untaxed| pay - untaxed }
    return 0.to_d unless left.sum.positive?

    returns = @joint ? [ left.sum ] : left
    owed = returns.sum { |income| @tables.sum { |table| income_tax(table, income) } } + @pays.sum { |pay, _| payroll_tax(pay) }
    (owed / left.sum * 100).round(1)
  end

  private
    def income_tax(table, income)
      taxable = [ income - table.fetch(:deduction, 0), 0 ].max
      brackets = table.fetch(:brackets)
      tax = brackets.each_with_index.sum do |(rate, from), index|
        upto = brackets.dig(index + 1, 1) || taxable
        ([ taxable, upto ].min - from).clamp(0..) * rate.to_d / 100
      end

      [ tax - table.fetch(:credit, 0), 0 ].max
    end

    def payroll_tax(pay)
      [ pay, RetirementPlan::SocialSecurity::PAY_LIMIT ].min * SOCIAL_SECURITY_RATE + pay * MEDICARE_RATE
    end
end
