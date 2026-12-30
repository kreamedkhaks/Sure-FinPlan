# frozen_string_literal: true

# What each account that funds the plan holds at every year end, in today's
# money: the chart split by account, and the years in a table. Formatting only:
# the figures come from a RetirementPlan::AccountProjection.
class RetirementPlans::AccountBalancesComponent < ViewComponent::Base
  attr_reader :projection, :currency

  # @param groups [Array<RetirementPlan::AccountRoles::Group>]
  def initialize(projection:, groups:, currency:)
    @projection = projection
    @groups = groups
    @currency = currency
  end

  def render?
    projection.present? && projection.rows.size >= 2 && parts.any?
  end

  def parts
    @parts ||= @groups.flat_map do |group|
      held = group.rows.map(&:account).select { |account| account.id.in?(funding_ids) }
      held.each_with_index.map do |account, index|
        RetirementPlans::ProjectionChartComponent::Part.new(
          name: account.name, color: group.color, opacity: RetirementPlans::ProjectionChartComponent.fade(index),
          amounts: projection.rows.to_h { |row| [ row.year, projection.real_balance(row, account.id) ] }
        )
      end
    end + new_roths
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end

  private
    # Money the plan converts, for someone without a Roth of their own.
    def new_roths
      ids = funding_ids.select { |id| id.start_with?(RetirementPlan::TaxStrategies::NEW_ROTH) }
      return [] if ids.empty?

      [ RetirementPlans::ProjectionChartComponent::Part.new(
        name: t("retirement_plans.new_roth"), color: "var(--color-green-600)", opacity: 1,
        amounts: projection.rows.to_h { |row| [ row.year, ids.sum { |id| projection.real_balance(row, id) } ] }
      ) ]
    end

    def funding_ids
      @funding_ids ||= projection.pool.pots.map(&:id).to_set
    end
end
