# What a plan takes off an estate on its way to the heirs.
module RetirementPlan::EstateTerms
  extend ActiveSupport::Concern

  RATES = %i[estate_heirs_tax_rate estate_selling_rate estate_admin_rate estate_charity_rate].freeze

  included do
    validates(*RATES, presence: true, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 })
  end

  def estate_terms
    RetirementPlan::Estate::Terms.new(heirs_tax_rate: estate_heirs_tax_rate, stepped_up_basis: estate_stepped_up_basis, selling_rate: estate_selling_rate,
                                      admin_rate: estate_admin_rate, charity_rate: estate_charity_rate, exemption: estate_exemption)
  end

  private
    # The federal estate tax is in dollars. A couple has both exemptions, as the
    # first to die leaves theirs to the other.
    def estate_exemption
      RetirementPlan::Taxes::Tables::ESTATE_EXEMPTION * (partner? ? 2 : 1) if user.family.currency == "USD"
    end
end
