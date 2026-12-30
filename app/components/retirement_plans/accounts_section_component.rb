# frozen_string_literal: true

# The accounts that fund a plan: as cards that each open on their growth and
# access, or one of them open beside what they all hold year by year.
# Formatting only: they come from RetirementPlan::AccountRoles.
class RetirementPlans::AccountsSectionComponent < ViewComponent::Base
  attr_reader :plan, :account_roles

  # Given a block, that is the account being changed, in place of the cards.
  #
  # @param outlook [RetirementPlan::Outlook, nil] for the chart beside it
  # @param editing [Account, nil] the account being changed
  # @param saved [RetirementPlan::Outlook, nil] the plan as it was saved, drawn
  #   as dashes, where `outlook` has changes that aren't
  # @param preview [Boolean] only what they come to, for its Turbo frame
  # @param errors [Array<String>] why the changes can't be drawn
  # @param texts [Hash] what the panel's rows now say, by step
  def initialize(plan:, account_roles:, outlook: nil, editing: nil, saved: nil, preview: false, errors: [], texts: {})
    @plan = plan
    @account_roles = account_roles
    @outlook = outlook
    @editing = editing
    @saved = saved
    @preview = preview
    @errors = errors
    @texts = texts
  end

  def call
    chart_part = ->(part) { part.with_chart { render(chart) } if chart? }
    return render(RetirementPlans::SectionOutlookComponent.new(**outlook_options), &chart_part) if @preview

    cards = @editing.nil?
    render RetirementPlans::SectionComponent.new(id: "plan-accounts", groups: groups, cards: cards, href: helpers.planning_accounts_path, empty_text: t("planning.sections.flows.no_accounts")) do |section|
      unless cards
        section.with_outlook(**outlook_options, &chart_part)
        section.with_panel { content }
      end
    end
  end

  private
    def groups
      account_roles.groups.filter_map do |group|
        accounts = funding(group)
        next if accounts.empty?

        RetirementPlans::SectionComponent::Group.new(key: group.key, name: group.name, color: group.color, items: accounts.map { |account| item(account) })
      end
    end

    def funding(group)
      group.rows.select { |row| row.role == :funds }.map(&:account)
    end

    def item(account)
      terms = helpers.account_terms_text(account, plan: plan, setting: settings[account.id])
      RetirementPlans::SectionComponent::Item.new(
        id: account.id, name: account.name, icon: account.accountable.icon, summary: terms.presence || t("planning.sections.usual_growth", rate: helpers.plan_percentage(plan.expected_annual_return)),
        amount: account.balance_money.format(precision: 0), href: helpers.edit_planning_account_setting_path(account, plan_id: plan.id), frame: :_top
      )
    end

    def settings
      @settings ||= plan.account_settings.includes(account: :accountable).index_by(&:account_id)
    end

    def outlook_options
      { figures: figures, chart_title: t("planning.sections.accounts.chart"), chart_hint: t("planning.sections.chart_hint"), errors: @errors, texts: @texts }
    end

    # What the account being changed holds, now and later.
    def figures
      return [] unless held?(projection)

      before = held?(saved_projection) ? balances_of(saved_projection) : {}
      balances_of(projection).map do |key, amount|
        was = before[key]
        RetirementPlans::SectionComponent::Figure.new(
          label: t("planning.sections.accounts.#{key}", age: plan.end_age), value: amount, hint: (t("planning.sections.was", amount: was) if was && was != amount)
        )
      end
    end

    def balances_of(projection)
      retired = projection.rows.find { |row| row.year == projection.simulation.retirement_year - 1 }
      { "at_retirement" => retired, "at_end" => projection.rows.last }.compact
        .transform_values { |row| helpers.short_money(Money.new(projection.real_balance(row, @editing.id), currency)) }
    end

    def held?(projection)
      projection.present? && projection.pool.pots.any? { |pot| pot.id == @editing.id }
    end

    def projection
      @projection ||= @outlook&.account_projection
    end

    def saved_projection
      @saved_projection ||= @saved&.account_projection
    end

    def chart?
      projection.present? && projection.rows.size >= 2
    end

    def chart
      simulation = projection.simulation
      RetirementPlans::ProjectionChartComponent.new(
        id: "plan-accounts-chart", simulation: simulation, currency: currency, parts: parts, measure: t("planning.sections.accounts.measure"),
        markers: RetirementPlans::Marker.all(simulation: simulation, milestones: [], fi_number: nil, own: plan.custom_milestones),
        compared_amounts: RetirementPlans::SectionComponent.compared(savings_in(saved_projection), savings_in(projection)), compared_name: t("planning.sections.saved_plan")
      )
    end

    def savings_in(projection)
      projection&.rows&.to_h { |row| [ row.year, row.end_value_real ] }
    end

    def parts
      pots = projection.pool.pots.map(&:id)
      account_roles.groups.flat_map do |group|
        funding(group).select { |account| account.id.in?(pots) }.each_with_index.map do |account, index|
          RetirementPlans::ProjectionChartComponent::Part.new(
            name: account.name, color: group.color, amounts: projection.rows.to_h { |row| [ row.year, projection.real_balance(row, account.id) ] },
            opacity: RetirementPlans::SectionComponent.opacity_beside(index, selected: account == @editing)
          )
        end
      end
    end

    def currency
      plan.user.family.currency
    end
end
