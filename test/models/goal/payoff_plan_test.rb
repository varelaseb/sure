require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

class Goal::PayoffPlanTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
  end

  # acceptance-projection: interest added to the balance, a monthly bill paying it
  test "each month carries what is owed, the interest added and the payment to zero" do
    loan = create_loan(owed: 10_000, rate: 12, paid: "added", day: 25)
    pay_monthly(loan, 2_000)
    goal = create_debt_goal(loan)

    months = goal.payoff_projection.months
    first, second = months

    assert_equal Date.new(2027, 1, 1), first.starts_on
    assert_equal Money.new(10_000, "USD"), first.owed_start
    assert_equal Money.new(100, "USD"), first.interest
    assert_equal Money.new(2_000, "USD"), first.payments
    assert_equal Money.new(8_100, "USD"), first.owed_end
    assert_equal Money.new(8_100, "USD"), second.owed_start
    assert_equal Money.new(81, "USD"), second.interest
    assert_equal Money.new(6_181, "USD"), second.owed_end

    assert months.last.paid_off?
    assert_equal months.last.starts_on, goal.paid_off_in
    assert_equal Date.new(2027, 6, 1), goal.paid_off_in
  end

  # Goals guide, Currencies: an unavailable rate never becomes 0 or 1:1.
  test "a payment no rate converts is left out, and the projection says it is incomplete" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    loan = create_loan(owed: 10_000)
    pay_monthly(loan, 2_000)
    debt_family.recurring_transactions.create!(
      name: "Euro top-up", account: checking, destination_account: loan, amount: 1_000, currency: "EUR",
      expected_day_of_month: 20, last_occurrence_date: Date.current, next_expected_date: Date.current,
      status: "active", manual: true
    )
    goal = create_debt_goal(loan)

    assert_equal Money.new(2_000, "USD"), goal.payoff_projection.months.first.payments
    assert_equal Date.new(2027, 5, 1), goal.paid_off_in
    assert goal.currency_conversion_incomplete?
    assert_equal Set["EUR"], goal.missing_exchange_rate_currencies
  end

  test "only the goal whose own projection left a payment out says so, though the plan holds both" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    usd_loan = create_loan(name: "USD only", owed: 10_000)
    eur_loan = create_loan(name: "Has EUR bill", owed: 10_000)
    pay_monthly(usd_loan, 1_000)
    pay_monthly(eur_loan, 1_000)
    pay_monthly(eur_loan, 500, currency: "EUR")
    debt_family.update!(debt_strategy: "my_order")
    usd_only = create_debt_goal(usd_loan)
    has_eur = create_debt_goal(eur_loan)
    plan = Goal::PayoffPlan.new(debt_family.reload)
    [ usd_only, has_eur ].each { |goal| goal.payoff_plan = plan }

    assert_not usd_only.currency_conversion_incomplete?
    assert_empty usd_only.missing_exchange_rate_currencies
    assert has_eur.currency_conversion_incomplete?
    assert_equal Set["EUR"], has_eur.missing_exchange_rate_currencies
    assert plan.conversion_incomplete?
    assert_equal Set["EUR"], plan.missing_rate_currencies
  end

  # projection-rollover: a left-out payment it would have received
  test "a payment left out of what rolls over flags the goal it rolls over to" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    first_loan = create_loan(name: "First", owed: 1_000)
    second_loan = create_loan(name: "Second", owed: 10_000)
    pay_monthly(first_loan, 1_000)
    pay_monthly(first_loan, 500, currency: "EUR")
    pay_monthly(second_loan, 1_000)
    debt_family.update!(debt_strategy: "my_order")
    create_debt_goal(first_loan)
    second = create_debt_goal(second_loan)
    plan = Goal::PayoffPlan.new(debt_family.reload)
    second.payoff_plan = plan

    assert_equal Money.new(1_000, "USD"), plan.projection_for(second).months[1].rolled_over
    assert second.currency_conversion_incomplete?
    assert_equal Set["EUR"], second.missing_exchange_rate_currencies
  end

  test "a rollover no rate converts to the next goal's currency flags that goal alone" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    euro_loan = create_loan(name: "Euro loan", owed: 1_000, currency: "EUR")
    usd_loan = create_loan(name: "USD loan", owed: 10_000)
    pay_monthly(euro_loan, 1_000)
    pay_monthly(usd_loan, 1_000)
    debt_family.update!(debt_strategy: "my_order")
    euro = create_debt_goal(euro_loan)
    usd = create_debt_goal(usd_loan)
    plan = Goal::PayoffPlan.new(debt_family.reload)
    [ euro, usd ].each { |goal| goal.payoff_plan = plan }

    assert_equal Money.new(0, "USD"), plan.projection_for(usd).months[1].rolled_over
    assert_not euro.currency_conversion_incomplete?
    assert usd.currency_conversion_incomplete?
    assert_equal Set["EUR"], usd.missing_exchange_rate_currencies
  end

  test "a projection every rate converts is complete" do
    goal = create_debt_goal(create_loan(owed: 10_000).tap { |loan| pay_monthly(loan, 2_000) })

    assert_not goal.currency_conversion_incomplete?
  end

  test "this month counts no interest once its interest day has passed, and only bills not yet paid" do
    loan = create_loan(owed: 10_000, rate: 12, paid: "added", day: 5)
    bill = pay_monthly(loan, 2_000)
    bill.recurring_occurrences.find_or_initialize_by(original_due_on: Date.new(2027, 1, 20))
        .update!(family: debt_family, currency: "USD", due_on: Date.new(2027, 1, 20), status: "paid", closed_at: Time.current)
    goal = create_debt_goal(loan)

    first = goal.payoff_projection.months.first
    assert_equal Money.new(0, "USD"), first.interest
    assert_equal Money.new(0, "USD"), first.payments
  end

  test "interest paid each month never reaches the projection" do
    loan = create_loan(owed: 10_000, rate: 29.27, stated_as: "ea", paid: "monthly", day: 25)
    pay_monthly(loan, 2_000)
    goal = create_debt_goal(loan)

    assert goal.payoff_projection.months.all? { |month| month.interest.zero? }
  end

  test "a debt that does not reach zero within five years has no payoff month" do
    loan = create_loan(owed: 100_000, rate: 12, paid: "added", day: 25)
    pay_monthly(loan, 1_000)
    goal = create_debt_goal(loan)

    assert_equal Goal::PayoffPlan::HORIZON_MONTHS, goal.payoff_projection.months.size
    assert_nil goal.paid_off_in
  end

  # acceptance-extra
  test "an extra amount a month pays the debt off sooner and saves interest, changing nothing" do
    loan = create_loan(owed: 10_000, rate: 12, paid: "added", day: 25)
    pay_monthly(loan, 1_000)
    goal = create_debt_goal(loan)

    what_if = goal.payoff_with_extra(1_000)

    assert_operator what_if.months_sooner, :>, 0
    assert_operator what_if.interest_saved, :>, Money.new(0, "USD")
    assert_equal goal.paid_off_in.advance(months: -what_if.months_sooner), what_if.paid_off_in
    assert_equal 1, debt_family.recurring_transactions.where(destination_account: loan).count
    assert_equal Date.new(2027, 11, 1), goal.paid_off_in
  end

  # rolled over, acceptance-debt-free
  test "a paid-off debt's payments roll over to the next debt goal, and the family is debt-free when the last is paid off" do
    first_loan = create_loan(name: "First", owed: 2_000)
    second_loan = create_loan(name: "Second", owed: 10_000)
    pay_monthly(first_loan, 1_000)
    pay_monthly(second_loan, 1_000)
    debt_family.update!(debt_strategy: "my_order")
    first = create_debt_goal(first_loan)
    second = create_debt_goal(second_loan)

    plan = Goal::PayoffPlan.new(debt_family.reload)
    first_projection = plan.projection_for(first)
    second_months = plan.projection_for(second).months

    assert_equal Date.new(2027, 2, 1), first_projection.paid_off_in
    assert_equal Money.new(0, "USD"), second_months[1].rolled_over
    assert_equal Money.new(1_000, "USD"), second_months[2].rolled_over
    # 10,000 less 1,000 in January and February, then 2,000 a month: zero in June.
    assert_equal Date.new(2027, 6, 1), plan.projection_for(second).paid_off_in
    assert_equal Date.new(2027, 6, 1), plan.debt_free_in
    assert_equal 5, plan.months_until(plan.debt_free_in)
    assert_equal Money.new(1_000, "USD"), plan.planned_monthly_payment(second)
  end

  test "a celebrated payoff keeps rolling its payments over to the next debt goal" do
    first_loan = create_loan(name: "First", owed: 1_000)
    second_loan = create_loan(name: "Second", owed: 10_000)
    pay_monthly(first_loan, 1_000)
    pay_monthly(second_loan, 1_000)
    first = create_debt_goal(first_loan)
    second = create_debt_goal(second_loan)
    first_loan.update!(balance: 0)
    first.reload.celebrate_payoff!

    months = Goal::PayoffPlan.new(debt_family.reload).projection_for(second.reload).months

    assert_equal Money.new(0, "USD"), months[0].rolled_over
    assert_equal Money.new(1_000, "USD"), months[1].rolled_over
  end

  test "no debt goal reaching zero means no debt-free month" do
    create_debt_goal(create_loan(owed: 10_000))

    assert_nil Goal::PayoffPlan.new(debt_family.reload).debt_free_in
  end
end
