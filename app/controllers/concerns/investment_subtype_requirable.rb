# For setup pages that create accounts from a provider's: an investment account
# isn't created until the user has said which type it is.
module InvestmentSubtypeRequirable
  extend ActiveSupport::Concern

  private
    # Whether any account chosen as an investment is missing a valid type.
    # Both hashes are keyed by the provider account's id.
    def investment_subtype_missing?(account_types, account_subtypes)
      account_types.each_pair.any? do |id, type|
        type.to_s.casecmp?("investment") && submitted_investment_subtype(account_subtypes, id).nil?
      end
    end

    def submitted_investment_subtype(account_subtypes, id)
      subtype = account_subtypes[id.to_s].to_s
      subtype if Investment::SUBTYPES.key?(subtype)
    end
end
