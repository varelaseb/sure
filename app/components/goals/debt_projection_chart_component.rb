# A debt goal's owed at each month end until it is paid off, with the target
# month marked (goals spec #goals-debt-detail). Months a goal earlier in the
# order rolls its payments over show apart; a target month after the payoff
# extends the months shown to it.
class Goals::DebtProjectionChartComponent < ApplicationComponent
  def initialize(goal:, projection:)
    @goal = goal
    @projection = projection
  end

  def chart_data
    months = @projection.months.map do |month|
      point(month.starts_on, owed: month.owed_end, rolled: month.rolled_over.positive?, paid_off: month.paid_off?)
    end
    months + months_to_target.map { |starts_on| point(starts_on, owed: nil, rolled: false, paid_off: false) }
  end

  def aria_label
    if @goal.target_month
      t("goals.show_debt.chart.aria_label_target", name: @goal.name, target: helpers.debt_goal_month(@goal.target_month))
    else
      t("goals.show_debt.chart.aria_label", name: @goal.name)
    end
  end

  def rolled_over?
    @projection.months.any? { |month| month.rolled_over.positive? }
  end

  private
    def point(starts_on, owed:, rolled:, paid_off:)
      {
        label: helpers.debt_goal_month(starts_on, format: "%b"),
        month: helpers.debt_goal_month(starts_on),
        owed: owed&.amount&.to_f,
        owed_label: owed&.format(precision: 0),
        rolled: rolled,
        paid_off: paid_off,
        target: starts_on == @goal.target_month
      }
    end

    def months_to_target
      last = @projection.months.last&.starts_on
      target = @goal.target_month
      return [] if last.nil? || target.nil? || target <= last

      count = [ Goal::PayoffPlan.months_between(last, target), Goal::PayoffPlan::HORIZON_MONTHS ].min
      (1..count).map { |offset| last.advance(months: offset) }
    end
end
