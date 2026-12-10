require "test_helper"
require Rails.root.join("test/support/cash_forecast_families").to_s

class CashForecast::MilestonesTest < ActiveSupport::TestCase
  include CashForecastFamilies

  setup do
    travel_to Date.new(2027, 1, 10)
  end

  # acceptance-forecast-milestone
  test "the month the first loan is paid off names the second debt goal up next and the payment that moves to it" do
    milestones = forecast_for(:forecast_debt_goals).milestones.all

    assert_equal [ "Car Loan" ], milestones.map { |milestone| milestone.goal.name }
    paid_off = milestones.first
    assert paid_off.paid_off?
    assert_equal Date.new(2027, 4, 1), paid_off.finished_in
    assert_equal "Student Loan", paid_off.up_next.name
    assert_equal Money.new(500, "USD"), paid_off.moves
  end

  # acceptance-forecast-savings
  test "the month a savings goal's pace reaches its target names it as reached" do
    milestones = forecast_for(:forecast_savings_goal).milestones

    reached = milestones.all.sole
    assert_equal "Emergency fund", reached.goal.name
    assert_not reached.paid_off?
    assert_equal Date.new(2027, 7, 1), reached.finished_in
    assert_nil reached.up_next
    assert_equal [ reached ], milestones.in(Date.new(2027, 7, 1))
    assert_empty milestones.in(Date.new(2027, 6, 1))
  end

  test "with no debt goal left, the next goal in the order is up next and no payment moves to it" do
    built = forecast_family(:forecast_debt_goals)
    built.goals.fetch(:student).destroy!
    built.family.goals.create!(name: "Holiday", target_amount: 50_000, currency: "USD",
                               goal_accounts: [ GoalAccount.new(account: built.accounts.fetch(:checking)) ])

    paid_off = forecast_for(:forecast_debt_goals).milestones.all.sole
    assert_equal "Holiday", paid_off.up_next.name
    assert_nil paid_off.moves
  end

  test "a paused goal never finishes on the forecast" do
    built = forecast_family(:forecast_savings_goal)
    built.goals.fetch(:emergency).pause!

    assert_empty forecast_for(:forecast_savings_goal).milestones.all
  end

  # forecast-milestone-cash
  test "milestones change no cash figure" do
    with_goals = forecast_for(:forecast_debt_goals).months.map { |month| [ month.money_in, month.money_out, month.cash_at_end ] }
    forecast_family(:forecast_debt_goals).family.goals.destroy_all

    assert_equal with_goals, forecast_for(:forecast_debt_goals).months.map { |month| [ month.money_in, month.money_out, month.cash_at_end ] }
  end
end
