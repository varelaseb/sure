require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# What the payoff moment shows (goals spec #payoff-moment-shows).
class Goal::PayoffMomentTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
    @first, @second = paid_off_first_of_two
    @plan = Goal::PayoffPlan.new(debt_family)
    @moment = Goal::PayoffMoment.due(Goal::Order.new(debt_family).goals, @plan)
  end

  test "is due for the paid-off debt goal and shows it at zero with what it took" do
    assert_equal @first.id, @moment.goal.id
    assert_equal Date.current, @moment.paid_off_on
    assert_equal Money.new(40_000_000, "COP"), @moment.started_money
    assert_equal 14, @moment.months_taken
    assert_equal Money.new(560_000, "COP"), @moment.interest_freed
  end

  test "ladders every debt goal in the order, the paid one checked" do
    assert_equal [ [ "Loan - Prestamo Juanca", true ], [ "Loan - Juanca", false ] ],
                 @moment.rungs.map { |rung| [ rung.goal.name, rung.paid? ] }
    assert_equal 1, @moment.cleared_count
    assert_equal @plan.projection_for(@second).paid_off_in, @moment.rungs.last.paid_off_in
  end

  test "unlocks the next debt goal with the paid debt's payment rolled over, paid off sooner" do
    unlock = @moment.unlock

    assert_equal @second.id, unlock.goal.id
    assert_equal Money.new(900_000, "COP"), unlock.own
    assert_equal Money.new(5_500_000, "COP"), unlock.rolled
    assert_equal Money.new(6_400_000, "COP"), unlock.payment
    assert_equal Goal::PayoffPlan.new(debt_family, debt_goals: [ @second ]).projection_for(@second).paid_off_in, unlock.was
    assert_equal @plan.projection_for(@second).paid_off_in, unlock.now
    assert_operator unlock.months_sooner, :>, 0
    assert_equal Goal::PayoffPlan.months_between(unlock.now, unlock.was), unlock.months_sooner
  end

  test "counts down to the month the last debt goal is paid off" do
    assert_equal @plan.debt_free_in, @moment.debt_free_in
    assert_equal @moment.unlock.now, @moment.debt_free_in
    assert_equal @plan.months_until(@moment.debt_free_in), @moment.months_to_debt_free
  end

  test "has nothing to unlock when no debt goal comes after" do
    order = Goal::Order.new(debt_family)
    order.debt_strategy = "my_order"
    order.move_up(@second)
    moment = Goal::PayoffMoment.due(Goal::Order.new(debt_family).goals, Goal::PayoffPlan.new(debt_family))

    assert_equal @first.id, moment.goal.id
    assert_nil moment.unlock
  end

  test "is not due once celebrated" do
    @first.celebrate_payoff!

    assert_nil Goal::PayoffMoment.due(Goal::Order.new(debt_family).goals, Goal::PayoffPlan.new(debt_family))
  end
end
