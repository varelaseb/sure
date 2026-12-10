# A debt goal's payoff projection month by month (goals spec
# #goals-debt-detail, #projection-lines): each month's payment, interest,
# any rolled over payments, and what it owes at the month's end, with the
# target month and the payoff month marked.
class Goals::DebtProjectionTableComponent < ApplicationComponent
  def initialize(goal:, projection:)
    @goal = goal
    @projection = projection
  end

  def months
    @projection.months
  end

  def target?(month)
    month.starts_on == @goal.target_month
  end

  def money(amount)
    amount.format(precision: 0)
  end

  def month_name(month)
    helpers.debt_goal_month(month.starts_on)
  end

  def row_class(month)
    "bg-success/5" if month.paid_off?
  end
end
