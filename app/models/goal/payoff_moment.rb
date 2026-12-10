# What the payoff moment shows for a debt goal just paid off (goals spec
# #payoff-moment-shows): the debt at zero, what it took, the plan's ladder,
# what the rollover unlocks for the next debt goal, and the debt-free month.
# Reads one payoff plan; changes nothing.
class Goal::PayoffMoment
  Rung = Data.define(:goal, :place, :paid_off_on, :paid_off_in) do
    def paid? = !paid_off_on.nil?
  end

  # `own` is the next goal's planned payment a month, `rolled` what the paid
  # debts before it now roll over; `was` and `now` its Paid off in without and
  # with that rollover.
  Unlock = Data.define(:goal, :own, :rolled, :was, :now) do
    def payment = own + rolled

    def months_sooner
      Goal::PayoffPlan.months_between(now, was) if was && now
    end
  end

  # The first active debt goal in the order Goals has not yet celebrated
  # paying off, or nil.
  def self.due(goals, plan)
    goal = goals.find(&:payoff_moment_due?)
    new(goal, plan) if goal
  end

  attr_reader :goal, :plan

  def initialize(goal, plan)
    @goal = goal
    @plan = plan
  end

  def paid_off_on
    @paid_off_on ||= goal.debt_paid_off_on
  end

  def started_money
    goal.debt_started_money
  end

  # Whole months from the month the goal was set to the month it was paid off.
  def months_taken
    Goal::PayoffPlan.months_between(goal.created_at.to_date.beginning_of_month, paid_off_on.beginning_of_month)
  end

  # The interest the debt charged a month on what it owed when the goal was
  # set, at its rate today; nil without a rate.
  def interest_freed
    debt = goal.debt_account.accountable
    return unless debt.respond_to?(:monthly_interest)

    rate = debt.respond_to?(:yearly_rate_on) ? debt.yearly_rate_on(plan.today) : debt.yearly_rate
    interest = debt.monthly_interest(started_money, rate)
    Money.new(interest.amount, goal.currency) if interest&.amount&.positive?
  end

  # Every debt goal in the plan as a rung, in order; paid ones carry their day.
  def rungs
    @rungs ||= plan.debt_goals.each_with_index.map do |debt_goal, index|
      paid_on = debt_goal.paid_off_on || (debt_goal.debt_paid_off_on if debt_goal.debt_paid_off?)
      Rung.new(goal: debt_goal, place: index + 1, paid_off_on: paid_on,
               paid_off_in: (plan.projection_for(debt_goal)&.paid_off_in unless paid_on))
    end
  end

  def cleared_count
    rungs.count(&:paid?)
  end

  # The next debt goal after this one not yet paid off, and what the paid
  # debts just before it now roll over to it (goals spec #projection-rollover);
  # nil when none comes after.
  def unlock
    return @unlock if defined?(@unlock)

    goals = plan.debt_goals
    at = goals.index { |listed| listed.id == goal.id }
    following = at && goals[(at + 1)..].find { |listed| !listed.debt_paid_off? }
    return @unlock = nil unless following

    rolling = paid_run_before(goals, goals.index(following))
    rolled = plan.sum_in(following.currency, rolling.map { |paid| plan.planned_monthly_payment(paid) })
    without = Goal::PayoffPlan.new(plan.family, debt_goals: goals - rolling, today: plan.today,
                                   missing_rate_currencies: plan.missing_rate_currencies)

    @unlock = Unlock.new(
      goal: following,
      own: plan.planned_monthly_payment(following),
      rolled: rolled,
      was: without.projection_for(following)&.paid_off_in,
      now: plan.projection_for(following)&.paid_off_in
    )
  end

  def debt_free_in
    plan.debt_free_in
  end

  def months_to_debt_free
    plan.months_until(debt_free_in)
  end

  private
    # The paid-off goals right before `index` in the plan: their bills roll
    # over to the goal at `index`.
    def paid_run_before(goals, index)
      goals[0...index].reverse.take_while(&:debt_paid_off?).reverse
    end
end
