class OtherAsset < ApplicationRecord
  include Accountable

  # Passed to Account.create_and_sync for the opening valuation.
  attribute :initial_balance, :decimal

  class << self
    def color
      "#12B76A"
    end

    def icon
      "plus"
    end

    def classification
      "asset"
    end
  end
end
