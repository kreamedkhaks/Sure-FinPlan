# frozen_string_literal: true

# What the user owns beside the savings that fund the plan, what they owe, and
# what the things they own are worth in every year. Formatting only: the figures
# come from RetirementPlan::AccountRoles and a RetirementPlan::NetWorth.
class RetirementPlans::AssetsSectionComponent < ViewComponent::Base
  # What each group's color follows, and which of the net worth's columns it is.
  GROUPS = { property: Property, vehicles: Vehicle, other: OtherAsset, debts: Loan }.freeze
  COLUMNS = %i[property vehicles other].freeze
  # The usual icon of other assets is a plus, which here adds one.
  ICONS = { "OtherAsset" => "package" }.freeze

  attr_reader :plan, :account_roles, :net_worth, :outlook, :currency, :estate

  # Given a block, that takes the list's place: the property being changed.
  #
  # @param net_worth [RetirementPlan::NetWorth, nil]
  # @param estate [RetirementPlan::Estate, nil] said under the list
  # @param editing [Account, nil] the property being changed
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
    GROUPS.keys.filter_map do |key|
      rows = rows_by_group.fetch(key, [])
      next if rows.empty? && !key.in?(%i[property vehicles])

      RetirementPlans::SectionComponent::Group.new(
        key: key, name: t("planning.sections.groups.#{key}"), color: color_of(key), total: (money(total_of(key)) if rows.any?), weight: (weight_of(key) if rows.any?),
        items: rows.map { |row| item(row) }, add: add_to(key)
      )
    end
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
    def rows_by_group
      @rows_by_group ||= account_roles.groups.flat_map(&:rows).reject { |row| row.role == :funds }.group_by do |row|
        case row.account.accountable_type
        when "Property" then :property
        when "Vehicle" then :vehicles
        else row.account.classification == "liability" ? :debts : :other
        end
      end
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
        RetirementPlans::ProjectionChartComponent::Part.new(name: t("planning.sections.groups.#{key}"), color: color_of(key),
                                                            opacity: @editing ? RetirementPlans::SectionComponent.opacity_beside(0, selected: key == :property) : 1,
                                                            amounts: net_worth.rows.to_h { |row| [ row.year, row.public_send(key) ] })
      end
    end

    def color_of(key)
      GROUPS.fetch(key).color
    end

    def item(row)
      account = row.account
      home = account.property?
      RetirementPlans::SectionComponent::Item.new(
        id: account.id, name: account.name, icon: ICONS.fetch(account.accountable_type) { account.accountable.icon },
        summary: row.role == :net_worth ? helpers.net_worth_terms_text(account, plan) : helpers.planning_role_text(row, plan: plan),
        amount: account.balance_money.format(precision: 0),
        href: home ? helpers.edit_planning_home_path(account, plan_id: plan.id) : helpers.account_path(account), frame: (frame if home)
      )
    end

    # A property opens in place of the list, or on its step's page from another.
    def frame
      cards? ? :_top : RetirementPlans::SectionComponent::FRAME
    end

    def add_to(key)
      href = case key
      when :property then helpers.new_property_path(return_to: helpers.planning_assets_path)
      when :vehicles then helpers.new_vehicle_path(return_to: helpers.planning_assets_path)
      else return
      end
      RetirementPlans::SectionComponent::Link.new(text: t("planning.sections.add.#{key}"), href: href)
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
