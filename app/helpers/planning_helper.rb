module PlanningHelper
  # What an account does in the plan, in words.
  def planning_role_text(row)
    if row.role == :repayments && row.until_year
      t("planning.accounts.roles.repayments_until", year: row.until_year)
    else
      t("planning.accounts.roles.#{row.role}")
    end
  end
end
