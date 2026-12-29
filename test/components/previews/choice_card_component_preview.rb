class ChoiceCardComponentPreview < ViewComponent::Preview
  # @param active toggle
  def default(active: false)
    render DS::ChoiceCard.new(title: "I'm working", description: "A job, a business or part-time", icon: "briefcase", active: active)
  end
end
