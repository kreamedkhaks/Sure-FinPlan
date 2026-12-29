# A rough share of someone's pay that goes to U.S. income and payroll tax, as if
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

  # `untaxed` is the part of the pay put into a workplace plan before tax. A
  # nil state leaves state tax out.
  def initialize(pay:, state: nil, untaxed: 0, filing: :single)
    @pay = pay.to_d
    @untaxed = untaxed.to_d
    @state = TABLES[:states][state.to_sym]&.dig(filing) if state.present?
    @federal = TABLES[:federal].fetch(filing)
  end

  # In percent, of the pay left after what goes into the workplace plan, which
  # is the part a plan's tax rate is on.
  def percent
    return 0.to_d unless taken_home.positive?

    ((income_tax(@federal) + (@state ? income_tax(@state) : 0) + payroll_tax) / taken_home * 100).round(1)
  end

  private
    def taken_home
      @pay - @untaxed
    end

    def income_tax(table)
      taxable = [ taken_home - table.fetch(:deduction, 0), 0 ].max
      brackets = table.fetch(:brackets)
      tax = brackets.each_with_index.sum do |(rate, from), index|
        upto = brackets.dig(index + 1, 1) || taxable
        ([ taxable, upto ].min - from).clamp(0..) * rate.to_d / 100
      end

      [ tax - table.fetch(:credit, 0), 0 ].max
    end

    def payroll_tax
      [ @pay, RetirementPlan::SocialSecurity::PAY_LIMIT ].min * SOCIAL_SECURITY_RATE + @pay * MEDICARE_RATE
    end
end
