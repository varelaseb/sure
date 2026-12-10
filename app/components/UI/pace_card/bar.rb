# Spent against the flexible budget, with a mark where should have spent by
# this week's end falls (docs/specs/spending-pace.spec.html#verdict-bar).
# The legend names the three amounts; a category row leaves it out.
class UI::PaceCard::Bar < ApplicationComponent
  include UI::PaceCard::Wording

  attr_reader :pace, :currency, :end_date, :legend

  def initialize(pace:, currency:, end_date:, legend: true)
    @pace = pace
    @currency = currency
    @end_date = end_date
    @legend = legend
  end

  def spent_percent
    percent_of_budget(pace.spent)
  end

  def mark_percent
    percent_of_budget(pace.should_have_spent)
  end

  def spent_money
    money(pace.spent)
  end

  def should_have_spent_money
    money([ pace.should_have_spent, 0 ].max)
  end

  def flexible_budget_money
    money(pace.flexible_budget)
  end

  erb_template <<~ERB
    <div class="relative" role="img" aria-label="<%= t("UI.pace_card.bar_label", spent: spent_money, should_have_spent: should_have_spent_money, budget: flexible_budget_money) %>">
      <div class="h-1.5 rounded-full bg-container-inset overflow-hidden">
        <div class="h-full rounded-full <%= fill_class %>" style="width: <%= spent_percent %>%" data-testid="pace-fill"></div>
      </div>
      <div class="absolute -top-1 -ml-px w-0.5 h-3.5 rounded-full bg-inverse" style="left: <%= mark_percent %>%" data-testid="pace-mark"></div>
      <% if legend %>
        <div class="mt-2 flex flex-wrap justify-between gap-x-4 gap-y-1 text-xs text-secondary privacy-sensitive" aria-hidden="true">
          <span><%= t("UI.pace_card.legend.spent_html", amount: strong(spent_money)) %></span>
          <span class="inline-flex items-center gap-1.5">
            <span class="w-0.5 h-2.5 rounded-full bg-inverse"></span>
            <%= t("UI.pace_card.legend.pace_html", amount: strong(should_have_spent_money)) %>
          </span>
          <span><%= t("UI.pace_card.legend.budget_html", amount: strong(flexible_budget_money)) %></span>
        </div>
      <% end %>
    </div>
  ERB

  private
    def percent_of_budget(amount)
      return 100 unless pace.flexible_budget.positive?

      (amount / pace.flexible_budget * 100).clamp(0, 100).round(1)
    end
end
