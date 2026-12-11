require "test_helper"

# December 2026 starts on a Tuesday: weeks Dec 1-6 (6 days), 7-13, 14-20,
# 21-27 and 28-31 (4 days). A 3,100 budget after bills over 31 days gives a
# week's share of 700, and 600 to the cut first week.
class Budget::PaceTest < ActiveSupport::TestCase
  START = Date.new(2026, 12, 1)
  FINISH = Date.new(2026, 12, 31)
  TODAY = Date.new(2026, 12, 16)

  test "a week spent within its allowance is on pace, with what it leaves" do
    pace = pace_for({ 3 => 600, 9 => 700, 15 => 300 })

    assert_equal "on_pace", pace.verdict
    assert_equal 700, pace.week_share
    assert_equal 400, pace.left_this_week
    assert_equal 0, pace.carried_from_last_week
    assert_equal 1_600, pace.spent
    # 1,500 left over 16 days, today included.
    assert_in_delta 656.25, pace.left_per_week, 0.001
    assert_operator pace.should_have_spent, :>, pace.spent
  end

  test "a quarter of a week's share past the allowance eases off" do
    pace = pace_for({ 3 => 600, 9 => 700, 15 => 875 })

    assert_equal "ease_off", pace.verdict
    assert_equal 175, pace.behind
    assert_operator pace.should_have_spent, :<, pace.spent
  end

  test "one and a half weeks' share past the allowance slows down, 2 weeks behind" do
    pace = pace_for({ 3 => 600, 9 => 700, 15 => 1_750 })

    assert_equal "slow_down", pace.verdict
    assert_equal 1_050, pace.behind
    assert_equal 2, pace.weeks_behind
  end

  test "last week's overspend is carried, so a quiet week stays behind" do
    pace = pace_for({ 3 => 600, 9 => 2_100 })

    assert_equal 1_400, pace.carried_from_last_week
    assert_equal(-700, pace.left_this_week)
    assert_equal "slow_down", pace.verdict
    assert_equal 1, pace.weeks_behind
  end

  test "on pace after a carry, it names what last week took" do
    pace = pace_for({ 3 => 600, 9 => 800, 15 => 100 })

    assert_equal "on_pace", pace.verdict
    assert_equal 100, pace.carried_from_last_week
    assert_equal 500, pace.left_this_week
  end

  test "an underspend is never carried and is set aside as surplus" do
    pace = pace_for({ 3 => 600, 9 => 300 })

    assert_equal "on_pace", pace.verdict
    assert_equal 700, pace.left_this_week
    assert_equal 400, pace.surplus
    # The surplus is not spendable in the weeks left.
    assert_in_delta (3_100 - 900 - 400) * 7 / 16.0, pace.left_per_week, 0.001
  end

  test "spending that reaches the budget after bills is over budget" do
    pace = pace_for({ 3 => 600, 9 => 700, 15 => 1_900 })

    assert_equal "over_budget", pace.verdict
    assert_equal 100, pace.over_by
    assert_equal 0, pace.left_per_week
  end

  test "a flexible budget of zero with nothing spent is on pace" do
    assert_equal "on_pace", pace_for({}, flexible_budget: 0).verdict
  end

  test "any spending against a flexible budget of zero is over budget" do
    pace = pace_for({ 3 => 5 }, flexible_budget: 0)

    assert_equal "over_budget", pace.verdict
    assert_equal 5, pace.over_by
  end

  test "spending that reaches the budget exactly is over budget" do
    assert_equal "over_budget", pace_for({ 3 => 3_100 }).verdict
  end

  test "once the month ends every week has ended, the last one counted in the surplus" do
    pace = pace_for({ 3 => 500, 9 => 700, 15 => 700, 22 => 700, 29 => 300 }, today: Date.new(2027, 1, 2))

    assert_equal FINISH.beginning_of_week(:monday), pace.this_week.start_date
    assert_equal 200, pace.surplus
  end

  test "the first week is cut at the period's start" do
    pace = pace_for({ 2 => 650 }, today: Date.new(2026, 12, 3))

    assert_equal START, pace.this_week.start_date
    assert_equal Date.new(2026, 12, 6), pace.this_week.end_date
    assert_equal(-50, pace.left_this_week)
    assert_equal "ease_off", pace.verdict
  end

  private
    def pace_for(spending_by_day, today: TODAY, flexible_budget: 3_100)
      Budget::Pace.new(
        flexible_budget: flexible_budget, start_date: START, end_date: FINISH, today: today,
        spent_through: ->(date) { spending_by_day.sum { |day, amount| START.change(day: day) <= date ? amount : 0 } }
      )
    end
end
