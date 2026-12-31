class DS::Card < DesignSystemComponent
  LINKED = "focus-ring hover:bg-container-hover motion-safe:transition-colors".freeze

  attr_reader :href, :opts

  # Generic bordered surface panel: bg-container + rounded-xl + shadow-border-xs.
  # Extracted from the Plan hub's budget/goals cards, which had this exact
  # shell hand-rolled twice (#2687 review) — reach for this instead of
  # repeating the class string for the next card-shaped panel.
  #
  # With `href:` the whole panel is a link. Its content is then phrasing, spans
  # rather than paragraphs.
  def initialize(href: nil, **opts)
    @href = href
    @opts = opts
  end

  def container_classes
    class_names("bg-container rounded-xl shadow-border-xs p-5 flex flex-col", (LINKED if href), opts[:class])
  end

  def container_opts
    opts.except(:class)
  end
end
