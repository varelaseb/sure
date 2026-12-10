module DebtGoalsHelper
  # The debt's yearly rate as it is stated, as in "22% EA"; nil without one.
  def debt_goal_rate(debt)
    return unless debt.respond_to?(:yearly_rate) && debt.yearly_rate.present?

    rate = number_to_percentage(debt.yearly_rate, precision: 2, strip_insignificant_zeros: true)
    t("debt_interest.summary.rate_#{debt.rate_stated_as}", rate: rate)
  end

  # A debt goal's amount in the family currency, at the rate every other
  # figure uses; nil when no rate is known yet.
  def debt_goal_in_family_currency(money)
    Goal::CurrencyConverter.new.convert(money, to: Current.family.currency).format(precision: 0)
  rescue Money::ConversionError
    nil
  end

  # The earliest target month the debt form offers: this month, or the goal's
  # own target month once it has passed, so editing keeps it.
  def debt_target_month_min(goal)
    [ Date.current.beginning_of_month, goal.target_month ].compact.min
  end

  def debt_goal_month(month, format: "%B %Y")
    l(month, format: format)
  end

  # What a debt goal's status rests on: the day it was paid off, or the month
  # it is paid off in against its target month.
  def debt_goal_status_context(goal)
    scope = "goals.show_debt.status"
    return t("#{scope}.paid_off_on", date: l(goal.debt_paid_off_on, format: :long)) if goal.debt_status == :paid_off
    return t("#{scope}.no_plan") if goal.paid_off_in.nil?

    month = debt_goal_month(goal.paid_off_in)
    target = goal.target_month && debt_goal_month(goal.target_month)
    ahead = goal.months_ahead_of_target.to_i

    if ahead.positive?
      t("#{scope}.before_target", month: month, target: target, count: ahead)
    elsif ahead.negative?
      t("#{scope}.after_target", month: month, target: target, count: -ahead)
    else
      t("#{scope}.in_month", month: month)
    end
  end
end
