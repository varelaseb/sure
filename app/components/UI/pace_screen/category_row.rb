# A category behind its own pace (docs/specs/spending-pace.spec.html#behind-row):
# its name and how much behind, its verdict's line, and its bar with the
# mark, marked by its verdict's color. Under a budget its subcategories
# share, each that spent this week. Pressing it opens the category in the
# month's budget.
class UI::PaceScreen::CategoryRow < ApplicationComponent
  include UI::PaceCard::Wording

  attr_reader :line_item, :budget

  def initialize(line:, budget:)
    @line_item = line
    @budget = budget
  end

  def pace
    line_item.pace
  end

  def currency
    budget.currency
  end

  def end_date
    budget.end_date
  end

  # The verdict's line, led by the verdict's word in place of the amount
  # behind, which the row already names beside the category.
  def row_line
    case verdict
    when "ease_off" then safe_join([ verdict_word, per_week_left ], " · ")
    when "slow_down" then safe_join([ verdict_word, weeks_behind_text, per_week_left ], " · ")
    when "over_budget" then t("UI.pace_screen.category_row.over_until", verdict: verdict_word, end_date: end_date_label)
    end
  end

  def href
    helpers.budget_path(budget, anchor: dom_id(line_item.budget_category))
  end

  erb_template <<~ERB
    <%= link_to href, class: "block px-4 py-3 hover:bg-container-inset active:bg-container-inset-hover transition-colors focus-ring", data: { testid: "pace-behind-row" } do %>
      <div class="flex items-center justify-between gap-3">
        <span class="flex min-w-0 items-center gap-2 font-medium text-primary">
          <%= helpers.icon verdict_icon, size: "sm", color: verdict_color %>
          <span class="truncate" data-testid="pace-behind-name"><%= line_item.name %></span>
        </span>
        <span class="shrink-0 font-medium privacy-sensitive <%= verdict_text_class %>" data-testid="pace-behind-amount"><%= behind_text %></span>
      </div>
      <p class="mt-0.5 pl-6 text-sm text-secondary privacy-sensitive" data-testid="pace-behind-line"><%= row_line %></p>
      <div class="mt-3 pl-6">
        <%= render UI::PaceCard::Bar.new(pace: pace, currency: currency, end_date: end_date, legend: false) %>
      </div>
      <% if line_item.subcategories.any? %>
        <dl class="mt-3 ml-6 space-y-1 border-l border-tertiary pl-3 text-sm" data-testid="pace-subcategories">
          <% line_item.subcategories.each do |sub| %>
            <%= render DS::DetailRow.new(label: sub.name, value: t("UI.pace_screen.category_row.this_week", amount: money(sub.spent)), align: :center, value_class: "privacy-sensitive") %>
          <% end %>
        </dl>
      <% end %>
    <% end %>
  ERB
end
