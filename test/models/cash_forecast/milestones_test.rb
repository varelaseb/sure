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

  # Goals guide, Currencies: an unavailable rate never becomes 0 or 1:1.
  test "a payment no rate converts is left out of the milestones, which say they are incomplete" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    built = forecast_family(:forecast_debt_goals)
    built.family.recurring_transactions.create!(
      name: "Euro car payment", account: built.accounts.fetch(:checking), destination_account: built.accounts.fetch(:car),
      amount: 500, currency: "EUR", expected_day_of_month: 20, last_occurrence_date: Date.current,
      next_expected_date: Date.current, status: "active", manual: true
    )

    milestones = forecast_for(:forecast_debt_goals).milestones
    paid_off = milestones.all.sole

    assert_equal Date.new(2027, 4, 1), paid_off.finished_in
    assert_equal Money.new(500, "USD"), paid_off.moves
    assert milestones.conversion_incomplete?
    assert_equal Set["EUR"], milestones.missing_rate_currencies
  end

  test "milestones every rate converts are complete" do
    assert_not forecast_for(:forecast_debt_goals).milestones.conversion_incomplete?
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
