# A linked row along the pace card's foot: a quiet note, or a warning that
# leads with its icon in the warning color.
class UI::PaceCard::FootRow < ApplicationComponent
  attr_reader :href, :text, :icon, :opts

  def initialize(href:, text:, icon: nil, **opts)
    @href = href
    @text = text
    @icon = icon
    @opts = opts
  end

  def classes
    class_names(
      "flex items-center gap-2 px-4 lg:px-5 py-3 min-h-12 lg:min-h-0 border-t border-tertiary last:rounded-b-xl font-medium",
      "hover:bg-container-inset active:bg-container-inset-hover transition-colors focus-ring",
      icon ? "text-base text-primary" : "text-sm text-secondary",
      opts[:class]
    )
  end

  erb_template <<~ERB
    <%= link_to href, class: classes, **opts.except(:class) do %>
      <%= helpers.icon(icon, size: "sm", color: "warning") if icon %>
      <%= text %>
      <%= helpers.icon "chevron-right", size: "sm", class: "ml-auto" %>
    <% end %>
  ERB
end
