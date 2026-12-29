class SliderFieldComponentPreview < ViewComponent::Preview
  # Grey until the user gives a number of their own.
  def with_estimate
    render DS::SliderField.new(name: "salary", label: "Salary", hint: "A year, before tax", max: 250_000, step: 1_000, estimate: 64_000, unit: :money, currency: "USD")
  end

  def percent
    render DS::SliderField.new(name: "rate", label: "Your 401(k)", max: 25, value: 8, unit: :percent)
  end

  def number
    render DS::SliderField.new(name: "age", label: "Stop working at", min: 40, max: 75, value: 65, ticks: (40..75).step(5).to_a)
  end
end
