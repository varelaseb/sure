# The categories behind their own pace, the most money behind first; with
# none, a line saying so in its place (docs/specs/spending-pace.spec.html#behind-list).
class UI::PaceScreen::BehindList < ApplicationComponent
  attr_reader :breakdown

  def initialize(breakdown:)
    @breakdown = breakdown
  end

  erb_template <<~ERB
    <% if breakdown.behind.any? %>
      <div data-testid="pace-behind-list">
        <%= render DS::Section.new(title: t("UI.pace_screen.behind.title"), count: breakdown.behind.size) do %>
          <% breakdown.behind.each do |line| %>
            <%= render UI::PaceScreen::CategoryRow.new(line: line, budget: breakdown.budget) %>
          <% end %>
        <% end %>
      </div>
    <% else %>
      <%= render DS::Card.new(class: "flex-row items-center gap-2", data: { testid: "pace-none-behind" }) do %>
        <%= helpers.icon "circle-check", color: "success" %>
        <p class="font-medium text-primary"><%= t("UI.pace_screen.behind.none") %></p>
      <% end %>
    <% end %>
  ERB
end
