# Where a household pays state and local tax, kept as a state, a place in it and
# the rate of a place that isn't in the tables. For the plan itself, and for a
# milestone that moves it.
module RetirementPlan::TaxHome
  extend ActiveSupport::Concern

  included do
    normalizes :tax_state, :tax_place, with: ->(value) { value.presence }
    before_validation :drop_tax_place_elsewhere

    validates :tax_state, inclusion: { in: ->(_) { RetirementPlan::Taxes::Tables.states.map(&:last) } }, allow_nil: true
    validates :tax_local_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }, allow_nil: true
  end

  def tax_local_rate_percent
    tax_local_rate && tax_local_rate * 100
  end

  def tax_local_rate_percent=(percent)
    self.tax_local_rate = BigDecimal(percent.to_s.strip, exception: false)&./(100)
  end

  def tax_residence
    RetirementPlan::Taxes::Residence.new(state: tax_state, place: tax_place, local_rate: tax_local_rate)
  end

  private
    def drop_tax_place_elsewhere
      self.tax_place = nil unless RetirementPlan::Taxes::Tables.place?(tax_state, tax_place)
      self.tax_local_rate = nil unless RetirementPlan::Taxes::Tables.elsewhere?(tax_place)
    end
end
