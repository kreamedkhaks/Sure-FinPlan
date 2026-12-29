# Parts of a whole as one thin bar, with a legend naming each part and its
# share. For what a balance is made up of, such as net worth by account type.
#
#   <%= render DS::SegmentedBar.new(segments: groups.map { |g| { label: g.name, weight: g.weight, color: g.color } }) %>
#
# The bar is decorative: the legend, or the caller's own list when
# `legend: false`, carries the same shares as text.
class DS::SegmentedBar < DesignSystemComponent
  SIZES = { sm: "h-1.5", md: "h-3" }.freeze

  attr_reader :segments, :legend, :opts

  # @param segments [Array<Hash>] each { label:, weight:, color: }; `weight` is
  #   a percentage, and `color` a CSS color, as it belongs to the data
  # @param size [Symbol] :sm (default) or :md
  # @param track [Boolean] show the rest of the bar, for parts that don't add
  #   up to the whole
  # @param legend [Boolean] pass false when a list beside the bar names the parts
  # @param opts [Hash] forwarded to the wrapping div
  def initialize(segments:, size: :sm, track: false, legend: true, **opts)
    @segments = segments
    @size = SIZES.key?(size) ? size : :sm
    @track = track
    @legend = legend
    @opts = opts
  end

  def bar_classes
    class_names("flex gap-1", @track && "bg-container-inset rounded-sm")
  end

  def segment_classes
    class_names(SIZES.fetch(@size), "rounded-sm")
  end

  # A part that is negative, such as an overdrawn group, has no width.
  def drawn_segments
    segments.select { |segment| segment[:weight].positive? }
  end

  def percent(segment)
    helpers.number_to_percentage(segment[:weight], precision: 0)
  end

  erb_template <<~ERB
    <%= tag.div class: class_names("space-y-4", opts[:class]), **opts.except(:class) do %>
      <div class="<%= bar_classes %>" aria-hidden="true">
        <% drawn_segments.each do |segment| %>
          <div class="<%= segment_classes %>" style="width: <%= segment[:weight] %>%; background-color: <%= segment[:color] %>;"></div>
        <% end %>
      </div>

      <% if legend %>
        <div class="flex flex-wrap gap-4">
          <% segments.each do |segment| %>
            <div class="flex items-center gap-2 text-sm">
              <div class="h-2.5 w-2.5 rounded-full" style="background-color: <%= segment[:color] %>;"></div>
              <p class="text-secondary"><%= segment[:label] %></p>
              <p class="text-primary font-mono privacy-sensitive"><%= percent(segment) %></p>
            </div>
          <% end %>
        </div>
      <% end %>
    <% end %>
  ERB
end
