# A row that folds a list of categories under a total: the No budget and
# On pace rows of the pace screen. Pressing it shows each with its amount.
class UI::PaceScreen::FoldRow < ApplicationComponent
  attr_reader :title, :total, :items, :open, :testid

  # `items` are [name, amount text] pairs.
  def initialize(title:, total:, items:, testid:, open: false)
    @title = title
    @total = total
    @items = items
    @testid = testid
    @open = open
  end

  erb_template <<~ERB
    <%= render DS::Disclosure.new(
      variant: :bare,
      open: open,
      class: "bg-container rounded-xl shadow-border-xs",
      summary_class: "list-none cursor-pointer focus-ring rounded-xl flex items-center gap-3 px-4 py-3 min-h-12 hover:bg-container-inset transition-colors",
      data: { testid: testid, controller: "auto-open", action: "toggle->auto-open#reveal" }
    ) do |disclosure| %>
      <% disclosure.with_summary_content do %>
        <span class="font-medium text-primary"><%= title %></span>
        <span class="ml-auto text-sm text-secondary privacy-sensitive"><%= total %></span>
        <%= helpers.disclosure_chevron %>
      <% end %>
      <dl class="space-y-2 border-t border-tertiary px-4 py-3 text-sm">
        <% items.each do |name, amount| %>
          <%= render DS::DetailRow.new(label: name, value: amount, align: :center, value_class: "privacy-sensitive") %>
        <% end %>
      </dl>
    <% end %>
  ERB
end
