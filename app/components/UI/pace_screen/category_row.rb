# A category's row on the pace screen (docs/specs/spending-pace.spec.html#behind-row):
# its name, what it spent this month, a bar of that against its budget in
# its own verdict's color, and its budget; with no pace of its own, what it
# spent alone (#behind-no-pace). Its subcategories follow under it. Pressing
# a row opens the category in the month's budget.
class UI::PaceScreen::CategoryRow < ApplicationComponent
  include UI::PaceCard::Wording

  # Shared with the list and its column heads so every row, including nested
  # subcategories, sizes its amount columns to the widest figure in the list.
  LIST_GRID = "grid grid-cols-[minmax(0,2fr)_auto_minmax(2.5rem,1fr)_auto] gap-x-2".freeze
  SUBGRID_ROW = "col-span-4 grid grid-cols-subgrid".freeze
  NAME_COLUMN = "flex min-w-0 items-center gap-2".freeze
  SPENT_COLUMN = "whitespace-nowrap text-right".freeze
  BAR_COLUMN = "min-w-0".freeze
  BUDGET_COLUMN = SPENT_COLUMN

  attr_reader :row, :budget, :subcategory

  def initialize(row:, budget:, subcategory: false)
    @row = row
    @budget = budget
    @subcategory = subcategory
  end

  delegate :pace, :category, :budget_category, to: :row
  delegate :currency, to: :budget

  # A shared subcategory's pace is its parent's, so it is no row without a budget.
  def testid
    pace || budget_category.inherits_parent_budget? ? "pace-row" : "pace-row-no-budget"
  end

  def href
    helpers.budget_path(budget, anchor: dom_id(budget_category))
  end

  def spent_money
    money(row.spent)
  end

  def budget_money
    money(budget_category[:budgeted_spending])
  end

  def bar_label
    t("UI.pace_screen.category_row.bar_label", spent: spent_money, budget: budget_money, verdict: verdict_word)
  end

  def name_classes
    class_names("truncate", subcategory ? "text-secondary" : "font-medium text-primary")
  end

  erb_template <<~ERB
    <li class="<%= SUBGRID_ROW %>" data-testid="<%= testid %>">
      <%= link_to href, class: "#{SUBGRID_ROW} items-center px-4 py-2.5 text-sm hover:bg-container-inset active:bg-container-inset-hover transition-colors focus-ring" do %>
        <span class="<%= NAME_COLUMN %>">
          <span class="flex shrink-0 <%= "ml-5" if subcategory %>" style="color: <%= category.color %>"><%= helpers.icon category.lucide_icon.presence || "circle", size: "sm", color: "current" %></span>
          <span class="<%= name_classes %>" data-testid="pace-row-name"><%= category.display_name %></span>
        </span>
        <span class="<%= SPENT_COLUMN %> font-medium text-primary tabular-nums privacy-sensitive" data-testid="pace-row-spent"><%= spent_money %></span>
        <span class="<%= BAR_COLUMN %>">
          <% if pace %>
            <%= render DS::ProgressBar.new(percent: budget_category.bar_width_percent, label: bar_label, tone: verdict_color, data: { testid: "pace-row-bar", verdict: verdict }) %>
          <% end %>
        </span>
        <span class="<%= BUDGET_COLUMN %> text-secondary tabular-nums privacy-sensitive" data-testid="pace-row-budget"><%= budget_money if pace %></span>
      <% end %>
      <% if row.subcategories.any? %>
        <ul class="<%= SUBGRID_ROW %>" data-testid="pace-subcategories">
          <% row.subcategories.each do |sub| %>
            <%= render UI::PaceScreen::CategoryRow.new(row: sub, budget: budget, subcategory: true) %>
          <% end %>
        </ul>
      <% end %>
    </li>
  ERB
end
