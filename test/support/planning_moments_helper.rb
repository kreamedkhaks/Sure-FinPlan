# Choosing when something in a plan is, in the one menu that is open.
module PlanningMomentsHelper
  def choose_moment(name)
    find("[data-moment-menu-target=option]", text: name).click
  end

  def pick_month(year:, month:)
    way = "[data-moment-menu-target=way][data-panel=month]"
    find(way).click if has_css?(way, wait: 0)
    find("[data-moment-menu-target=yearInput]").set(year)
    find("[data-moment-menu-target=monthButton][aria-label='#{month}']").click
    click_button I18n.t("planning.moment.done")
  end
end
