# The changes made in the panel beside a plan's chart: to the plan's own
# settings, and to the amounts, rates and dates of its lines. They can be
# applied to draw the plan with them, or saved together.
#
# The panel asks for ages where the plan keeps dates, so a retirement age moves
# the retirement date by whole years and leaves its day alone.
class RetirementPlan::Inputs
  SETTINGS = %i[
    safe_withdrawal_rate_percent expected_annual_return_percent savings_rate_percent retirement_date
    birth_year birth_month partner_birth_month end_age inflation_rate_percent mode return_volatility_percent withdrawal_cut_percent success_target_percent
    pay_growth_rate_percent part_time_share_percent part_time_from part_time_to
    tax_by_bracket tax_joint tax_state tax_place tax_local_rate_percent insurance_household_size
  ].concat(RetirementPlan::TypeGrowth::STORED.map { |type| :"#{type}_growth_rate_percent" }).freeze
  ALLOCATION = { allocation: RetirementPlan::GlidePath::FIELDS }.freeze
  RETIREMENT = %i[retirement_age retirement_month].freeze
  STREAM = %i[amount growth_rate_percent tax_rate_percent contribution_rate_percent employer_rate_percent
              start_anchor start_edge start_offset_years start_year start_month end_anchor end_edge end_offset_years end_year end_month].freeze

  attr_reader :plan

  # @param streams [Hash] what changed in each line, by its id
  def initialize(plan, settings: {}, streams: {})
    @plan = plan
    @settings = settings.to_h.symbolize_keys
    @streams = streams.to_h
  end

  # The plan with the changes, saved nowhere. Validating a line also works out
  # its yearly amount, which the simulation reads.
  def apply
    age = @settings[:retirement_age].presence || (plan.retirement_age unless @settings.key?(:retirement_date))
    plan.assign_attributes(@settings.except(*RETIREMENT))
    plan.retire_at(age: age, month: @settings[:retirement_month])
    changed_streams.each { |stream| stream.assign_attributes(@streams.fetch(stream.id)) }
    self
  end

  def valid?
    # Every one is asked, for its messages.
    [ plan, *changed_streams ].map(&:valid?).all?
  end

  # What is wrong, naming the line it is wrong with.
  def error_messages
    plan.errors.reject { |error| error.attribute == :streams }.map(&:full_message) +
      changed_streams.flat_map { |stream| stream.errors.full_messages.map { |message| "#{stream.name}: #{message}" } }
  end

  # The settings, the lines and the seeding of a new plan commit together, so a
  # failure part-way leaves none of them behind. Two saves at once queue on the
  # plan's row lock. The lock reloads, so it is taken before the changes are
  # applied, and the assets are converted before it, so a provider call for a
  # missing rate is not made under it.
  def save(as_of:)
    plan.convert_assets(as_of: as_of)

    RetirementPlan.transaction do
      plan.lock!
      apply
      raise ActiveRecord::Rollback unless valid?

      plan.save!
      changed_streams.each(&:save!)
      plan.seed_streams!(as_of: as_of)
      true
    end || false
  end

  private
    # A line deleted since the panel was opened is passed over.
    def changed_streams
      plan.streams.select { |stream| @streams.key?(stream.id) }
    end
end
