# The pace card at the top of Home (docs/specs/spending-pace.spec.html):
# this month's verdict, what this week leaves, and a bar of spending
# against the budget after bills. With no budget, it asks for one.
class UI::PaceCard < ApplicationComponent
  VERDICT_ICONS = {
    "on_pace" => [ "circle-check", "success" ],
    "ease_off" => [ "gauge", "warning" ],
    "slow_down" => [ "gauge", "warning" ],
    "over_budget" => [ "triangle-alert", "destructive" ]
  }.freeze

  FILL_CLASSES = {
    "on_pace" => "bg-success",
    "ease_off" => "bg-warning",
    "slow_down" => "bg-warning",
    "over_budget" => "bg-destructive"
  }.freeze

  attr_reader :budget, :month, :cash_short_on

  # `budget` is this month's, or nil when there is none; `month` names the
  # month the card is about either way. `cash_short_on` is the day the cash
  # warning finds cash running short, or nil when it finds none.
  def initialize(budget:, month: Date.current, cash_short_on: nil)
    @budget = budget
    @month = budget&.start_date || month
    @cash_short_on = cash_short_on
  end

  def pace
    budget&.pace
  end

  def label
    t("UI.pace_card.label", month: month_name)
  end

  def verdict
    pace.verdict
  end

  def verdict_word
    t("UI.pace_card.verdicts.#{verdict}")
  end

  def verdict_icon
    VERDICT_ICONS.fetch(verdict)
  end

  def fill_class
    FILL_CLASSES.fetch(verdict)
  end

  # The line under the verdict, its lead in bold: on pace, only the amount
  # left this week (#verdict-table).
  def line
    case verdict
    when "on_pace"
      carried = pace.carried_from_last_week
      safe_join([
        t("UI.pace_card.on_pace.left_html", amount: strong(money(pace.left_this_week))),
        (t("UI.pace_card.on_pace.carried", amount: money(carried)) if carried.positive?),
        t("UI.pace_card.on_pace.per_week", amount: money(pace.left_per_week), end_date: end_date)
      ].compact, " · ")
    when "ease_off"
      safe_join([ strong(t("UI.pace_card.ease_off.behind", amount: money(pace.behind))), t("UI.pace_card.per_week_left", amount: money(pace.left_per_week)) ], " · ")
    when "slow_down"
      safe_join([ strong(t("UI.pace_card.slow_down.behind", count: pace.weeks_behind)), t("UI.pace_card.per_week_left", amount: money(pace.left_per_week)) ], " · ")
    when "over_budget"
      safe_join([ strong(t("UI.pace_card.over_budget.over", amount: money(pace.over_by))), t("UI.pace_card.over_budget.until", end_date: end_date) ], " ")
    end
  end

  def spent_percent
    return pace.spent > pace.flexible_budget ? 100 : 0 unless pace.flexible_budget.positive?

    percent_of_budget(pace.spent)
  end

  def mark_percent
    return 0 unless pace.flexible_budget.positive?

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

  def income_over_money
    budget&.budgeted_over_expected_income_money&.then { |over| over.format(precision: 0) }
  end

  def cash_short_line
    t("UI.pace_card.cash_short", date: I18n.l(cash_short_on, format: "%b %-d"))
  end

  private
    def strong(text)
      tag.strong(text, class: "font-medium text-primary")
    end

    def money(amount)
      Money.new(amount, budget.currency).format(precision: 0)
    end

    def end_date
      I18n.l(budget.end_date, format: "%b %-d")
    end

    def month_name
      I18n.l(month, format: "%B")
    end

    def percent_of_budget(amount)
      (amount / pace.flexible_budget * 100).clamp(0, 100).round(1)
    end
end
