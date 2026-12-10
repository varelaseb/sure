# The pace screen (docs/specs/spending-pace.spec.html#behind): the month's
# verdict as the pace card shows it, the categories behind pace, the
# spending no budget judges, the categories on pace folded, and one link to
# the month's budget.
class UI::PaceScreen < ApplicationComponent
  attr_reader :breakdown

  delegate :budget, to: :breakdown

  def initialize(breakdown:)
    @breakdown = breakdown
  end

  def money(amount)
    Money.new(amount, budget.currency).format(precision: 0)
  end

  def no_budget_items
    breakdown.no_budget.map { |spending| [ spending.name, money(spending.spent) ] }
  end

  def on_pace_items
    breakdown.on_pace.map { |line| [ line.name, t("UI.pace_screen.on_pace.left", amount: money(line.pace.left_this_week)) ] }
  end

  def month_name
    I18n.l(budget.start_date, format: "%B")
  end

  erb_template <<~ERB
    <div class="space-y-4 pb-6 lg:pb-12">
      <%= render DS::Card.new(data: { testid: "pace-screen-verdict" }) do %>
        <%= render UI::PaceCard::Summary.new(pace: budget.pace, currency: budget.currency, end_date: budget.end_date) %>
      <% end %>

      <%= render UI::PaceScreen::BehindList.new(breakdown: breakdown) %>

      <% if breakdown.no_budget.any? %>
        <%= render UI::PaceScreen::FoldRow.new(
          title: t("UI.pace_screen.no_budget.title"),
          total: t("UI.pace_screen.no_budget.spent", amount: money(breakdown.no_budget_spent)),
          items: no_budget_items,
          testid: "pace-no-budget-row"
        ) %>
      <% end %>

      <% if breakdown.on_pace.any? %>
        <%= render UI::PaceScreen::FoldRow.new(
          title: t("UI.pace_screen.on_pace.title", count: breakdown.on_pace.size),
          total: t("UI.pace_screen.on_pace.left_this_week", amount: money(breakdown.left_this_week_on_pace)),
          items: on_pace_items,
          testid: "pace-on-pace-row",
          open: breakdown.behind.empty?
        ) %>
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
