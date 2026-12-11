# The pace screen (docs/specs/spending-pace.spec.html#behind): the month's
# verdict as the pace card shows it, every category by its own pace, and one
# link to the month's budget.
class UI::PaceScreen < ApplicationComponent
  attr_reader :breakdown

  delegate :budget, to: :breakdown

  def initialize(breakdown:)
    @breakdown = breakdown
  end

  def month_name
    I18n.l(budget.start_date, format: "%B")
  end

  erb_template <<~ERB
    <div class="space-y-4 pb-6 lg:pb-12">
      <%= render DS::Card.new(data: { testid: "pace-screen-verdict" }) do %>
        <%= render UI::PaceCard::Summary.new(pace: budget.pace, currency: budget.currency, end_date: budget.end_date) %>
      <% end %>

      <%= render DS::Card.new(flush: true, class: "py-2 #{UI::PaceScreen::CategoryRow::LIST_GRID}", data: { testid: "pace-category-list" }) do %>
        <div class="<%= UI::PaceScreen::CategoryRow::SUBGRID_ROW %> items-center px-4 py-2 text-xs font-medium uppercase text-secondary" aria-hidden="true">
          <span class="<%= UI::PaceScreen::CategoryRow::NAME_COLUMN %>"></span>
          <span class="<%= UI::PaceScreen::CategoryRow::SPENT_COLUMN %>"><%= t("UI.pace_screen.spent") %></span>
          <span class="<%= UI::PaceScreen::CategoryRow::BAR_COLUMN %>"></span>
          <span class="<%= UI::PaceScreen::CategoryRow::BUDGET_COLUMN %>"><%= t("UI.pace_screen.budget") %></span>
        </div>
        <ul class="<%= UI::PaceScreen::CategoryRow::SUBGRID_ROW %>">
          <% breakdown.rows.each do |row| %>
            <%= render UI::PaceScreen::CategoryRow.new(row: row, budget: budget) %>
          <% end %>
        </ul>
      <% end %>

      <%= render DS::Link.new(
        text: t("UI.pace_screen.budget_link", month: month_name),
        variant: :outline,
        icon: "arrow-right",
        icon_position: :right,
        href: helpers.budget_path(budget),
        full_width: true,
        data: { testid: "pace-budget-link" }
      ) %>
    </div>
  ERB
end
