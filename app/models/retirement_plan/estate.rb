# What a plan leaves behind: everything owned when it ends, less what is owed
# and what goes to taxes and costs before the heirs have it.
#
# Pure, like RetirementPlan::Simulation, and counted once, at the end of the
# plan's last year. Amounts are in today's money.
#
# Money in a 401(k), an IRA or health savings is taxed as the heirs' income
# when they take it out. Cash and a Roth owe nothing. An investment's gain goes
# untaxed too when its basis is stepped up to its value at death, as U.S. law
# has it.
#
# What goes to charity comes first out of what would lose most on the way: the
# untaxed accounts, then property, which is no longer sold by the heirs. It
# stays in `net`, as the user still decided where it went.
#
# Left out: state estate and inheritance taxes, trusts, and tax on the gain of
# a home.
class RetirementPlan::Estate
  # What heirs in the middle federal brackets pay on a long-term gain.
  GAINS_TAX_RATE = BigDecimal("0.15")

  # The rates that come off, as fractions. `exemption` is what the federal
  # estate tax leaves alone, nil where there is no such tax.
  Terms = Data.define(:heirs_tax_rate, :stepped_up_basis, :selling_rate, :admin_rate, :charity_rate, :exemption)

  attr_reader :terms, :savings, :property, :other, :debts

  # @param savings what funds the plan, of which `untaxed` owes tax as income
  #   when it comes out and `gain` is what investments rose by
  # @param other what is owned beside savings and property
  # @param debts what is owed, as a positive figure
  def initialize(terms:, savings:, untaxed: 0, gain: 0, property: 0, other: 0, debts: 0)
    @terms = terms
    @savings = [ savings, 0 ].max.to_d
    @untaxed = untaxed.to_d.clamp(0, @savings)
    @gain = gain.to_d.clamp(0, @savings)
    @property = property.to_d
    @other = other.to_d
    @debts = debts.to_d
  end

  def gross
    savings + property + other
  end

  def charity
    gross * terms.charity_rate
  end

  def heirs_income_tax
    (@untaxed - untaxed_given) * terms.heirs_tax_rate
  end

  def heirs_gains_tax
    terms.stepped_up_basis ? BigDecimal("0") : @gain * GAINS_TAX_RATE
  end

  def selling_costs
    (property - property_given) * terms.selling_rate
  end

  def admin_costs
    gross * terms.admin_rate
  end

  def federal_tax
    return BigDecimal("0") if terms.exemption.nil?

    [ gross - debts - charity - terms.exemption, 0 ].max * RetirementPlan::Taxes::Tables::ESTATE_RATE
  end

  # What is left of it, charity's part included.
  def net
    gross - debts - heirs_income_tax - heirs_gains_tax - selling_costs - admin_costs - federal_tax
  end

  def to_heirs
    net - charity
  end

  private
    def untaxed_given
      [ charity, @untaxed ].min
    end

    def property_given
      [ charity - untaxed_given, property ].min
    end
end
