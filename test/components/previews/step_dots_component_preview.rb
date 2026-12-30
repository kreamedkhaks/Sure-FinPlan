class StepDotsComponentPreview < ViewComponent::Preview
  # @param current number
  # @param reached number
  def default(current: 1, reached: 2)
    render DS::StepDots.new(steps: %w[You Work Taxes Income], label: "Steps", current: current.to_i, reached: reached.to_i)
  end
end
