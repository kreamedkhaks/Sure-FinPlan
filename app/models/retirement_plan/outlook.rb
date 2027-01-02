# What a plan's pages show of its year-by-year projection, worked out once
# for one reference date: the simulation, the FIRE answer behind it and the
# milestones on its path.
class RetirementPlan::Outlook
  attr_reader :plan, :as_of

  def initialize(plan, as_of:)
    @plan = plan
    @as_of = as_of
  end

  # FIRE mode's answer; nil for a traditional plan.
  def solution
    return @solution if defined?(@solution)

    @solution = (plan.solve(as_of: as_of) if fire?)
  end

  def simulation
    return @simulation if defined?(@simulation)

    @simulation = if fire?
      solution&.retirement_year && plan.simulation(as_of: as_of, retirement_year: solution.retirement_year, retirement_on: solution.retirement_on)
    else
      plan.simulation(as_of: as_of)
    end
  end

  # The first day of retirement; nil for a plan without one. A plan with nothing
  # to project yet still has its date.
  def retirement_day
    return simulation.retirement_on || Date.new(simulation.retirement_year, 1, 1) if simulation

    plan.retirement_date unless fire?
  end

  def milestones
    @milestones ||= simulation ? plan.milestones(as_of: as_of, simulation: simulation, projection: projection) : []
  end

  # What the milestones are measured against; nil without spending to base it on.
  def fi_number
    projection.fi_number
  end

  # How far today's savings are towards it, as a ratio; nil without one.
  def progress
    projection.progress
  end

  def account_roles(balance_sheet:)
    @roles ||= {}.compare_by_identity
    @roles[balance_sheet] ||= RetirementPlan::AccountRoles.new(plan, balance_sheet: balance_sheet, as_of: as_of)
  end

  # The list, chart and estate share one path per balance sheet. A preview
  # with an unsaved account always builds its own path.
  def net_worth(balance_sheet:, changed: nil)
    return if simulation.blank?

    if changed
      return build_net_worth(RetirementPlan::AccountRoles.new(plan, balance_sheet: balance_sheet, as_of: as_of, changed: changed))
    end

    @net_worths ||= {}.compare_by_identity
    @net_worths[balance_sheet] ||= build_net_worth(account_roles(balance_sheet: balance_sheet))
  end

  # The same path account by account; nil without one, or without accounts.
  def account_projection
    return if simulation.blank?

    plan.account_pool(as_of: as_of)&.then do |accounts|
      RetirementPlan::AccountProjection.new(simulation: simulation, pool: accounts.pool, balances: accounts.balances)
    end
  end

  # Whether the retirement the page shows has spending to fund. Spending
  # left out for want of a rate that would count from the retirement year
  # on is not missing: the page says it waits on the rate instead of asking
  # for spending the user already has.
  def spending
    return :present if plan.birth_year.nil?
    return :present if !fire? && plan.retirement_date.nil?

    retirement_year = fire? ? as_of.year : plan.planned_retirement_year(as_of: as_of)
    return :present if plan.retirement_spending?(as_of: as_of, retirement_year: retirement_year)

    plan.unconverted_retirement_spending?(as_of: as_of, retirement_year: retirement_year) ? :unconverted : :missing
  end

  # What is left out of the figures for want of an exchange rate, by kind: an
  # expense left out makes the plan look better than it is, so pages say so.
  def unconverted
    @unconverted ||= {
      streams: plan.unconverted_stream_count(as_of: as_of),
      accounts: plan.unconverted_account_count(as_of: as_of)
    }.select { |_, count| count.positive? }
  end

  # What the plan's income and spending come to this year.
  def projection
    @projection ||= plan.projection(as_of: as_of)
  end

  # What is saved when they retire, in today's money: at the end of the year
  # before, or now when that is this year or behind them.
  def savings_at_retirement
    row = simulation.rows.find { |one| one.year == simulation.retirement_year - 1 }
    row ? [ row.end_value_real, 0 ].max : simulation.current_assets
  end

  # What is left when the plan ends, in today's money.
  def savings_at_end
    [ simulation.rows.last.end_value_real, 0 ].max
  end

  # What the plan leaves behind; nil without a path to its end.
  def estate(balance_sheet:)
    end_of_plan = net_worth(balance_sheet: balance_sheet)&.at_end or return

    RetirementPlan::Estate.new(terms: plan.estate_terms, savings: end_of_plan.savings, untaxed: untaxed_at_end.fetch(:income), gain: untaxed_at_end.fetch(:gain),
                               property: end_of_plan.property, other: end_of_plan.vehicles + end_of_plan.other, debts: end_of_plan.debts)
  end

  private
    def build_net_worth(roles)
      RetirementPlan::NetWorth.new(
        simulation: simulation, groups: roles.groups,
        property_rate: plan.property_growth_rate, own_rates: plan.home_growth_rates, purchases: plan.purchase_schedules(as_of: as_of, moments: simulation.moments)
      )
    end

    # Without tax by the brackets the gain isn't known, and what is untaxed goes
    # by the type of each account.
    def untaxed_at_end
      @untaxed_at_end ||= simulation.untaxed_at_end || { income: account_projection&.held_at_end(%i[pretax health]) || 0, gain: 0 }
    end

    def fire?
      plan.mode == "fire"
    end
end
