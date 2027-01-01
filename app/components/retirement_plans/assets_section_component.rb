# frozen_string_literal: true

# What the user owns beside the savings that fund the plan, what they owe, and
# what the things they own are worth in every year. Formatting only: the figures
# come from RetirementPlan::AccountRoles and a RetirementPlan::NetWorth.
class RetirementPlans::AssetsSectionComponent < ViewComponent::Base
  COLORS = RetirementPlan::Belonging::COLORS
  # Which of them are columns of the net worth.
  COLUMNS = %i[property vehicles other].freeze

  attr_reader :plan, :account_roles, :net_worth, :outlook, :currency, :estate

  # Given a block, that takes the list's place: what is being added or changed.
  #
  # @param net_worth [RetirementPlan::NetWorth, nil]
  # @param estate [RetirementPlan::Estate, nil] said under the list
  # @param editing [Account, nil] the account of what is being changed
  # @param saved [RetirementPlan::NetWorth, nil] as the plan was saved, drawn as
  #   dashes, where `net_worth` has changes that aren't
  # @param preview [Boolean] only what they come to, for its Turbo frame
  # @param errors [Array<String>] why the changes can't be drawn
  # @param texts [Hash] what the panel's rows now say, by step
  def initialize(plan:, account_roles:, net_worth:, outlook:, currency:, estate: nil, cards: false, editing: nil, saved: nil, preview: false, errors: [], texts: {})
    @plan = plan
    @account_roles = account_roles
    @net_worth = net_worth
    @outlook = outlook
    @currency = currency
    @estate = estate
    @cards = cards
    @editing = editing
    @saved = saved
    @preview = preview
    @errors = errors
    @texts = texts
  end

  def cards?
    @cards
  end

  def groups
    [ *held_groups, *planned_group ]
  end

  def held_groups
    COLORS.keys.filter_map do |key|
      rows = rows_by_group.fetch(key, [])
      next if rows.empty?

      RetirementPlans::SectionComponent::Group.new(
        key: key, name: t("planning.sections.groups.#{group_name(key)}"), color: COLORS.fetch(key), total: money(total_of(key)), weight: weight_of(key), items: rows.map { |row| item(row) }
      )
    end
  end

  def add
    RetirementPlans::SectionComponent::Link.new(text: t("planning.sections.assets.add"), href: helpers.choose_planning_belongings_path(plan_id: plan.id))
  end

  # The two ways to add something real, over the list.
  def chooser
    RetirementPlans::ChooserComponent.new(groups: [ RetirementPlans::ChooserComponent::Group.new(name: nil, color: "var(--color-planning)", choices: helpers.real_asset_choices) ],
                                          address: ->(choice) { helpers.new_planning_purchase_path(plan_id: plan.id, mode: choice.key) }, frame: :modal, columns: 1)
  end

  def outlook_options
    { figures: figures, chart_title: t("planning.sections.assets.chart"), chart_hint: t("planning.sections.chart_hint"), errors: @errors, texts: @texts }
  end

  def figures
    owned = COLUMNS.sum { |key| total_of(key) }
    [
      figure("today", owned),
      *(figure("at_retirement", net_worth.at_retirement, before: @saved&.at_retirement) if net_worth&.at_retirement),
      *(figure("at_end", net_worth.at_end, before: @saved&.at_end, age: net_worth.at_end.age) if net_worth),
      *(figure("owed", total_of(:debts)) if total_of(:debts).positive?)
    ]
  end

  def chart?
    net_worth.present? && parts.any? && outlook.simulation.rows.size >= 2
  end

  def chart
    RetirementPlans::ProjectionChartComponent.new(id: "plan-assets-chart", simulation: outlook.simulation, currency: currency, parts: parts, measure: t("planning.sections.assets.measure"),
                                                  compared_amounts: RetirementPlans::SectionComponent.compared(yearly(@saved), yearly(net_worth)), compared_name: t("planning.sections.saved_plan"),
                                                  markers: RetirementPlans::Marker.all(simulation: outlook.simulation, milestones: [], fi_number: nil, own: plan.custom_milestones))
  end

  private
    # What the plan buys later, which is nobody's account yet.
    def planned_group
      purchases = plan.purchases.reject(&:new_record?)
      return if purchases.empty?

      # Those that wait for what the plan never reaches come last.
      earliest = RetirementPlan::PurchaseSchedule.earliest(outlook.as_of)
      purchases = purchases.sort_by { |purchase| [ purchase.schedule.dates(moments, earliest: earliest).first&.jd || Float::INFINITY, purchase.created_at ] }

      RetirementPlans::SectionComponent::Group.new(
        key: :planned, name: t("planning.purchases.list.title"), color: "var(--color-planning)", items: purchases.map { |purchase|
          RetirementPlans::SectionComponent::Item.new(
            id: purchase.id, name: purchase.name, icon: purchase.icon, summary: helpers.planned_purchase_summary(purchase, moments, as_of: outlook.as_of), amount: Money.new(purchase.price, currency).format(precision: 0),
            href: helpers.edit_planning_purchase_path(purchase, plan_id: plan.id), frame: :modal
          )
        }
      )
    end

    def moments
      @moments ||= outlook.simulation&.moments || plan.milestone_moments(as_of: outlook.as_of)
    end

    def rows_by_group
      @rows_by_group ||= account_roles.groups.flat_map(&:rows).reject { |row| row.switchable? }.group_by { |row| RetirementPlan::Belonging.kind_of(row.account).group }
    end

    def total_of(key)
      rows_by_group.fetch(key, []).sum(BigDecimal("0")) { |row| row.account.converted_balance }
    end

    # Against everything owned, debts too, so that a mortgage reads beside its home.
    def weight_of(key)
      owned = COLUMNS.sum { |column| total_of(column) }
      owned.positive? ? (total_of(key) / owned * 100).clamp(0, 100).round(1) : 0
    end

    def worth_in(row)
      COLUMNS.sum { |column| row.public_send(column) }
    end

    def parts
      @parts ||= COLUMNS.select { |key| total_of(key).positive? }.map do |key|
        RetirementPlans::ProjectionChartComponent::Part.new(name: t("planning.sections.groups.#{group_name(key)}"), color: COLORS.fetch(key),
                                                            opacity: @editing ? RetirementPlans::SectionComponent.opacity_beside(0, selected: key == RetirementPlan::Belonging.kind_of(@editing).group) : 1,
                                                            amounts: net_worth.rows.to_h { |row| [ row.year, row.public_send(key) ] })
      end
    end

    def group_name(key)
      key == :other ? :valuables : key
    end

    def item(row)
      account = row.account
      RetirementPlans::SectionComponent::Item.new(
        id: account.id, name: account.name, icon: RetirementPlan::Belonging.kind_of(account).icon,
        summary: row.role == :net_worth ? helpers.net_worth_terms_text(account, plan) : helpers.planning_role_text(row, plan: plan),
        amount: account.balance_money.format(precision: 0),
        href: account.property? ? helpers.edit_planning_home_path(account, plan_id: plan.id) : helpers.edit_planning_belonging_path(account, plan_id: plan.id), frame: frame
      )
    end

    # One opens in place of the list, or on its step's page from another.
    def frame
      cards? ? :_top : RetirementPlans::SectionComponent::FRAME
    end

    def yearly(net_worth)
      net_worth&.rows&.to_h { |row| [ row.year, worth_in(row) ] }
    end

    # `amount` is one, or a year of the net worth, with what it was before.
    def figure(key, amount, before: nil, **values)
      value, was = [ amount, before ].map { |one| one.is_a?(RetirementPlan::NetWorth::Row) ? money(worth_in(one)) : one && money(one) }
      RetirementPlans::SectionComponent::Figure.new(label: t("planning.sections.assets.#{key}", **values), value: value,
                                                    hint: (t("planning.sections.was", amount: was) if was && was != value))
    end

    def money(amount)
      helpers.short_money(Money.new(amount, currency))
    end
end
