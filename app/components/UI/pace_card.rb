# The pace card at the top of Home (docs/specs/spending-pace.spec.html):
# this month's verdict, what this week leaves, and a bar of spending
# against the budget after bills; pressing it opens the pace screen. With
# no budget, it asks for one.
class UI::PaceCard < ApplicationComponent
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

  def income_over_money
    budget&.budgeted_over_expected_income_money&.then { |over| over.format(precision: 0) }
  end

  def cash_short_line
    t("UI.pace_card.cash_short", date: I18n.l(cash_short_on, format: "%b %-d"))
  end

  private
    def month_name
      I18n.l(month, format: "%B")
    end
end
