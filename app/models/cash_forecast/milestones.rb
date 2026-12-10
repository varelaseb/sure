# The goals finishing within the forecast's months (goals spec
# #forecast-milestones): a debt goal the month its payoff plan reaches zero, a
# one-off savings goal the month its pace reaches its target. They change no
# cash figure.
#
# A paid-off debt names the goal up next: the next debt goal in the order not
# yet paid off, which its payments roll over to, with the payment a month that
# moves to it; with none, the next goal in the order not yet finished.
class CashForecast::Milestones
  Milestone = Data.define(:goal, :finished_in, :up_next, :moves) do
    def paid_off? = goal.debt?
  end

  attr_reader :family, :currency, :today

  def initialize(family, from:, through:, currency: family.currency, today: Date.current)
    @family = family
    @months = from..through
    @currency = currency
    @today = today
  end

  def all
    @all ||= order.filter_map do |goal|
      month = finished_in[goal.id]
      milestone_for(goal, month) if month && @months.cover?(month)
    end.sort_by.with_index { |milestone, index| [ milestone.finished_in, index ] }
  end

  def in(month_start)
    all.select { |milestone| milestone.finished_in == month_start }
  end

  private
    def milestone_for(goal, month)
      return Milestone.new(goal:, finished_in: month, up_next: nil, moves: nil) unless goal.debt?

      up_next = next_goal_after(goal, month)
      Milestone.new(goal:, finished_in: month, up_next:, moves: (moving_to(up_next, month) if up_next&.debt?))
    end

    def next_goal_after(goal, month)
      later = order.drop(order.index(goal) + 1).reject { |other| finished_by?(other, month) }
      later.find(&:debt?) || later.first
    end

    # What rolls over to `goal` from the month after `month`: the planned
    # payments of the debt goals just before it in the plan paid off by then.
    def moving_to(goal, month)
      before = plan.debt_goals.take_while { |debt_goal| debt_goal.id != goal.id }
      rolling = before.reverse.take_while { |debt_goal| finished_by?(debt_goal, month) }
      total = rolling.sum(Money.new(0, currency)) { |debt_goal| convert(plan.planned_monthly_payment(debt_goal)) }
      total if total.positive?
    end

    def finished_by?(goal, month)
      done_in = finished_in.fetch(goal.id) { plan.projection_for(goal)&.paid_off_in }
      done_in.present? && done_in <= month
    end

    def finished_in
      @finished_in ||= order.to_h do |goal|
        [ goal.id, goal.debt? ? plan.projection_for(goal).paid_off_in : savings_reached_in(goal) ]
      end
    end

    # A reserve holds a level and never finishes; a goal already reached
    # finished before the forecast.
    def savings_reached_in(goal)
      return if goal.maintained?

      goal.reached_at_pace_on&.beginning_of_month
    end

    def order
      @order ||= Goal::Order.new(family).goals.tap do |goals|
        Goal.inject_backing_math!(goals.reject(&:debt?), family)
      end
    end

    def plan
      @plan ||= Goal::PayoffPlan.new(family, today: today)
    end

    def convert(money)
      converter.convert(money, to: currency)
    rescue Money::ConversionError
      Money.new(0, currency)
    end

    def converter
      @converter ||= Goal::CurrencyConverter.new
    end
end
