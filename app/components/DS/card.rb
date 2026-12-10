class DS::Card < DesignSystemComponent
  attr_reader :opts

  # Generic bordered surface panel: bg-container + rounded-xl + shadow-border-xs.
  # Extracted from the Plan hub's budget/goals cards, which had this exact
  # shell hand-rolled twice (#2687 review) — reach for this instead of
  # repeating the class string for the next card-shaped panel.
  # `flush: true` drops the padding, for a card whose rows run edge to edge
  # and pad themselves, such as a row that is a link of its own.
  def initialize(flush: false, **opts)
    @flush = flush
    @opts = opts
  end

  def container_classes
    class_names("bg-container rounded-xl shadow-border-xs flex flex-col", { "p-5" => !@flush }, opts[:class])
  end

  def container_opts
    opts.except(:class)
  end
end
