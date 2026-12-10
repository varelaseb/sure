require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

class Goal::PayoffTrialTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
  end

  test "the range runs to a third of what the debt owes, at one significant figure, in fiftieths" do
    trial = Goal::PayoffTrial.new(create_debt_goal(create_loan(owed: 16_200_000, currency: "COP")))

    assert_equal 5_000_000, trial.max
    assert_equal 100_000, trial.step
  end

  test "a small debt still moves at least one unit a step" do
    trial = Goal::PayoffTrial.new(create_debt_goal(create_loan(owed: 30)))

    assert_equal 10, trial.max
    assert_equal 1, trial.step
  end

  test "the amount tried snaps to a step and stays within the range" do
    goal = create_debt_goal(create_loan(owed: 16_200_000, currency: "COP"))

    assert_equal 2_100_000, Goal::PayoffTrial.new(goal, "2050000").amount
    assert_equal 5_000_000, Goal::PayoffTrial.new(goal, "9000000").amount
    assert_equal 0, Goal::PayoffTrial.new(goal, "-5").amount
    assert_equal 0, Goal::PayoffTrial.new(goal, "lots").amount
    assert_not Goal::PayoffTrial.new(goal).tried?
  end

  # acceptance-extra
  test "an extra amount a month says how much sooner the debt is paid off and the interest it saves" do
    loan = create_loan(owed: 10_000, rate: 12, paid: "added", day: 25)
    pay_monthly(loan, 2_000)
    goal = create_debt_goal(loan)
    trial = Goal::PayoffTrial.new(goal, 1_200)

    assert_equal Date.new(2027, 6, 1), goal.paid_off_in
    assert_equal Date.new(2027, 4, 1), trial.what_if.paid_off_in
    assert_equal 2, trial.what_if.months_sooner
    assert trial.what_if.interest_saved.positive?
    assert_operator trial.what_if.interest_saved, :<, trial.interest_total_money
  end
end
