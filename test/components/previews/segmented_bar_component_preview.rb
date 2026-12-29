class SegmentedBarComponentPreview < ViewComponent::Preview
  SEGMENTS = [
    { label: "Investments", weight: 62, color: "var(--color-blue-600)" },
    { label: "Property", weight: 25, color: "var(--color-cyan-500)" },
    { label: "Cash", weight: 13, color: "var(--color-violet-500)" }
  ].freeze

  # @param size select ["sm", "md"]
  # @param legend toggle
  def default(size: "sm", legend: true)
    render DS::SegmentedBar.new(segments: SEGMENTS, size: size.to_sym, legend: legend)
  end

  def part_of_a_whole
    render DS::SegmentedBar.new(segments: SEGMENTS.last(1), size: :md, track: true, legend: false)
  end
end
