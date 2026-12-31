class ChoiceRowComponentPreview < ViewComponent::Preview
  def default
    render DS::ChoiceRow.new(title: "New strategy", description: "Build your own", icon: "sliders-horizontal", href: "#")
  end

  # @param active toggle
  def button(active: false)
    render DS::ChoiceRow.new(title: "Quick", description: "Get fast results", icon: "zap", active: active)
  end
end
