# frozen_string_literal: true

# Where what a plan saves goes, which accounts it draws on once that stops, and
# what goes in and comes out in every year. Formatting only: the figures come
# from the outlook's simulation and the plan's RetirementPlan::AccountPool.
class RetirementPlans::FlowsSectionComponent < ViewComponent::Base
  COLORS = { saving: "var(--color-green-600)", drawing: "var(--color-yellow-500)" }.freeze
  ICONS = { cash: "banknote", taxable: "chart-line", retirement: "landmark" }.freeze

  attr_reader :plan, :outlook, :currency

  def initialize(plan:, outlook:, currency:, cards: false)
    @plan = plan
    @outlook = outlook
    @currency = currency
    @cards = cards
  end

  def cards?
    @cards
  end

  def groups
    return [] if pool.nil?

    [ group(:saving, [ *priority_items, left_over, *workplace_savings ]), group(:drawing, draws) ]
  end

  def figures
    return [] if simulation.nil?

    drawn = simulation.rows.select { |row| row.year > simulation.retirement_year }
    [
      figure("saved", simulation.rows.sum { |row| saved_in(row) }),
      *(figure("drawn", drawn.sum { |row| drawn_in(row) } / drawn.size) if drawn.any?),
      figure("at_end", outlook.savings_at_end, age: plan.end_age)
    ]
  end

  def chart?
    simulation.present? && simulation.rows.size >= 2 && simulation.rows.any? { |row| (saved_in(row) + drawn_in(row)).positive? }
  end

  def chart
    RetirementPlans::ProjectionChartComponent.new(id: "plan-flows-chart", simulation: simulation, currency: currency, parts: parts, measure: t("planning.sections.flows.measure"),
                                                  markers: RetirementPlans::Marker.all(simulation: simulation, milestones: [], fi_number: nil, own: plan.custom_milestones))
  end

  # The accounts what is left over each year can go to.
  def savings_accounts
    @savings_accounts ||= plan.eligible_funding_accounts.where(id: plan.funding_account_ids).includes(:accountable).order(:name).to_a
  end

  private
    def simulation
      outlook.simulation
    end

    def pool
      @pool ||= plan.account_pool(as_of: outlook.as_of)&.pool
    end

    def accounts
      @accounts ||= plan.user.family.accounts.where(id: pool.pots.map(&:id)).index_by(&:id)
    end

    # The first year that lives on the accounts: which are open by then depends on it.
    def drawing_year
      simulation&.retirement_year || outlook.as_of.year
    end

    def group(key, items)
      RetirementPlans::SectionComponent::Group.new(key: key, name: t("planning.sections.flows.#{key}"), color: COLORS.fetch(key), items: items)
    end

    def priority_items
      pool.targets.map.with_index(1) do |(id, target), place|
        account = accounts.fetch(id)
        name = t("planning.sections.flows.place", place: place, account: account.name)
        item("target-#{id}", name, t("planning.savings_accounts.form.target"), "goal", amount: Money.new(target, currency).format)
      end
    end

    def left_over
      item("left-over", t("planning.sections.flows.left_over"), t("planning.sections.flows.goes_to", account: accounts.fetch(pool.savings_to).name), "piggy-bank")
    end

    def workplace_savings
      plan.streams.flat_map do |stream|
        stream.contributions.select { |one| (one.own_rate + one.employer_rate).positive? }.map do |one|
          account = accounts.fetch(one.account_id) { accounts.fetch(pool.retirement_savings_to) }
          rates = helpers.retirement_stream_contributions(stream, own: one.own_rate, employer: one.employer_rate)
          item(one.id, stream.name, "#{rates.upcase_first} · #{t("planning.sections.flows.goes_to", account: account.name).downcase_first}", "briefcase",
               href: helpers.edit_retirement_plan_stream_path(stream, plan_id: plan.id))
        end
      end
    end

    def draws
      order = pool.order_in(drawing_year)
      [ *order, *(pool.pots - order) ].select { |pot| accounts.key?(pot.id) }.map.with_index(1) do |pot, place|
        account = accounts.fetch(pot.id)
        name = pot.in?(order) ? t("planning.sections.flows.place", place: place, account: account.name) : account.name
        item(account.id, name, access_text(pot), ICONS.fetch(pot.kind, "chart-line"), amount: account.balance_money.format(precision: 0),
             href: helpers.edit_planning_account_setting_path(account, plan_id: plan.id))
      end
    end

    def access_text(pot)
      rate = pot.penalty_in(drawing_year)
      if pot.locked_in?(drawing_year)
        opens = pot.access_year if pot.access_year && pot.access_year <= plan.birth_year + plan.end_age
        opens ? t("planning.sections.flows.closed_until", year: opens) : t("planning.sections.flows.closed")
      elsif rate.positive?
        t("planning.sections.flows.penalty", rate: helpers.plan_percentage(rate), year: pot.access_year)
      else
        t("planning.sections.flows.open")
      end
    end

    def item(id, name, summary, icon, amount: nil, href: nil)
      RetirementPlans::SectionComponent::Item.new(id: id, name: name, summary: summary, icon: icon, amount: amount, href: href, frame: (:_top if href))
    end

    def parts
      { saving: :saved_in, drawing: :drawn_in }.map do |key, amount|
        RetirementPlans::ProjectionChartComponent::Part.new(name: t("planning.sections.flows.#{key}_part"), color: COLORS.fetch(key), opacity: 1,
                                                            amounts: simulation.rows.to_h { |row| [ row.year, send(amount, row) ] })
      end
    end

    # In today's money, as every chart is.
    def saved_in(row)
      row.contribution / simulation.inflation_to_end_of(row.year)
    end

    # What left the accounts, which is less than the year needed once they are empty.
    def drawn_in(row)
      left = row.start_value + row.growth + row.contribution - row.end_value
      [ left, 0 ].max / simulation.inflation_to_end_of(row.year)
    end

    def figure(key, amount, **values)
      RetirementPlans::SectionComponent::Figure.new(label: t("planning.sections.flows.#{key}", **values), value: helpers.short_money(Money.new(amount, currency)))
    end
end
