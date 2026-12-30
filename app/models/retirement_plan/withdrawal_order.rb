# Which money a plan spends first, by type.
#
# The order is of money that is free to take. What still has an early withdrawal
# penalty comes after all of that, whatever its type, and in this order only
# where the penalty is the same: see RetirementPlan::AccountPool#draws_in.
module RetirementPlan::WithdrawalOrder
  extend ActiveSupport::Concern

  included do
    normalizes :withdrawal_order, with: ->(order) { order == RetirementPlan::AccountPool::SOURCES.map(&:to_s) ? [] : order }

    validate :withdrawal_order_has_every_source, if: -> { withdrawal_order.any? }
  end

  # Every type of money, first to last. An empty column is the usual order, and a
  # type the saved one doesn't know of goes at its end.
  def withdrawal_sources
    usual = RetirementPlan::AccountPool::SOURCES
    (withdrawal_order.map(&:to_sym) & usual) | usual
  end

  def usual_withdrawal_order?
    withdrawal_order.empty?
  end

  # Puts the types given in that order, in the places they had between them, so
  # that types the plan has no money in stay where they were.
  def reorder_withdrawals(sources)
    moved = sources.map(&:to_sym).uniq & RetirementPlan::AccountPool::SOURCES
    rest = moved.dup
    self.withdrawal_order = withdrawal_sources.map { |source| (moved.include?(source) ? rest.shift : source).to_s }
  end

  private
    def withdrawal_order_has_every_source
      errors.add(:withdrawal_order, :invalid) unless withdrawal_order.sort == RetirementPlan::AccountPool::SOURCES.map(&:to_s).sort
    end
end
