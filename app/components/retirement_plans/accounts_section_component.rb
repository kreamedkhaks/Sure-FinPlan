# frozen_string_literal: true

# The accounts that fund a plan as cards, each opening on its growth and access.
# Formatting only: they come from RetirementPlan::AccountRoles.
class RetirementPlans::AccountsSectionComponent < ViewComponent::Base
  attr_reader :plan, :account_roles

  def initialize(plan:, account_roles:)
    @plan = plan
    @account_roles = account_roles
  end

  def call
    render RetirementPlans::SectionComponent.new(id: "plan-accounts", groups: groups, cards: true, href: helpers.planning_accounts_path, empty_text: t("planning.sections.flows.no_accounts"))
  end

  private
    def groups
      account_roles.groups.filter_map do |group|
        accounts = group.rows.select { |row| row.role == :funds }.map(&:account)
        next if accounts.empty?

        RetirementPlans::SectionComponent::Group.new(key: group.key, name: group.name, color: group.color, items: accounts.map { |account| item(account) })
      end
    end

    def item(account)
      terms = helpers.account_terms_text(account, plan: plan, setting: settings[account.id])
      RetirementPlans::SectionComponent::Item.new(
        id: account.id, name: account.name, icon: account.accountable.icon, summary: terms.presence || t("planning.sections.usual_growth", rate: helpers.plan_percentage(plan.expected_annual_return)),
        amount: account.balance_money.format(precision: 0), href: helpers.edit_planning_account_setting_path(account, plan_id: plan.id), frame: :modal
      )
    end

    def settings
      @settings ||= plan.account_settings.includes(account: :accountable).index_by(&:account_id)
    end
end
