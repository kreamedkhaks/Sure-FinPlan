module PlanningHelper
  # What a plan is called: its own name, "Main plan" for a main one without
  # one, and a What If by the plan it is of.
  def plan_name(plan)
    if plan.what_if?
      t("planning.plans.what_if_of", name: plan_name(plan.baseline))
    else
      plan.name || t("planning.plans.main")
    end
  end

  # What an account does in the plan, in words.
  def planning_role_text(row)
    if row.role == :repayments && row.until_year
      t("planning.accounts.roles.repayments_until", year: row.until_year)
    elsif row.role == :net_worth
      net_worth_role_text(row.account)
    else
      t("planning.accounts.roles.#{row.role}")
    end
  end

  private
    # How RetirementPlan::NetWorth projects an account the plan does not fund from.
    def net_worth_role_text(account)
      case account.accountable_type
      when "Property" then t("planning.accounts.roles.property")
      when "Vehicle"
        t("planning.accounts.roles.vehicle", rate: number_to_percentage(RetirementPlan::NetWorth::VEHICLE_DEPRECIATION * 100, precision: 0))
      when "Loan" then t("planning.accounts.roles.unpaid_loan")
      else t("planning.accounts.roles.steady")
      end
    end
end
