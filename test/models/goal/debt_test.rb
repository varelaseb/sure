require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

class Goal::DebtTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
  end

  # acceptance-new-debt-goal: the goal starts at what the debt owes, nothing paid down
  test "a debt goal is named for its debt and starts at what it owes" do
    loan = create_loan(owed: 40_000_000, currency: "COP")
    goal = create_debt_goal(loan, target: Date.new(2027, 5, 3))

    assert goal.debt?
    assert_equal "Davivienda", goal.name
    assert_equal "landmark", goal.icon
    assert_equal "COP", goal.currency
    assert_equal Money.new(40_000_000, "COP"), goal.debt_started_money
    assert_equal Money.new(40_000_000, "COP"), goal.debt_owed_money
    assert_equal Money.new(0, "COP"), goal.debt_paid_down_money
    assert_equal 0, goal.progress_percent
    assert_equal Date.new(2027, 5, 1), goal.target_month
  end

  # acceptance-paid-down
  test "a debt whose balance fell shows what is paid down and its progress" do
    loan = create_loan(owed: 10_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 7_500)

    goal.reload
    assert_equal Money.new(7_500, "USD"), goal.debt_owed_money
    assert_equal Money.new(2_500, "USD"), goal.debt_paid_down_money
    assert_equal BigDecimal("0.25"), goal.debt_progress
    assert_equal 25, goal.progress_percent
  end

  # acceptance-grown
  test "a debt grown past where it started shows nothing paid down and no progress" do
    loan = create_loan(owed: 10_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 10_400)

    goal.reload
    assert_equal Money.new(0, "USD"), goal.debt_paid_down_money
    assert_equal 0, goal.debt_progress
    assert_equal 0, goal.progress_percent
  end

  test "editing the goal never changes what the debt owed when it was set" do
    goal = create_debt_goal(create_loan(owed: 10_000))

    assert_not goal.update(target_amount: 9_000)
    assert goal.errors.of_kind?(:target_amount, :locked_for_debt_goal)
  end

  # acceptance-on-track: EA rate, interest paid each month, monthly bill clears it before the target
  test "a debt paid off before its target month is on track by how many months" do
    loan = create_loan(owed: 10_000, rate: 29.27, stated_as: "ea", paid: "monthly", day: 5)
    pay_monthly(loan, 2_500)
    goal = create_debt_goal(loan, target: Date.new(2027, 6, 1))

    assert_equal :on_track, goal.status
    assert_equal Date.new(2027, 4, 1), goal.paid_off_in
    assert_equal 2, goal.months_ahead_of_target
  end

  # acceptance-behind
  test "a debt paid off after its target month is behind by how many months" do
    loan = create_loan(owed: 10_000)
    pay_monthly(loan, 2_500)
    goal = create_debt_goal(loan, target: Date.new(2027, 2, 1))

    assert_equal :behind, goal.status
    assert goal.behind_pace?
    assert_equal Date.new(2027, 4, 1), goal.paid_off_in
    assert_equal(-2, goal.months_ahead_of_target)
  end

  # acceptance-no-payment
  test "a debt no bill pays is behind with no payoff month" do
    goal = create_debt_goal(create_loan(owed: 10_000))

    assert_equal :behind, goal.status
    assert_nil goal.paid_off_in
    assert_nil goal.months_ahead_of_target
  end

  test "a debt has at most one live debt goal, and one that owes nothing has none" do
    loan = create_loan(owed: 10_000)
    create_debt_goal(loan)

    second = debt_family.goals.new(goal_type: "debt", debt_account: loan, target_date: Date.new(2027, 6, 1))
    assert_not second.valid?
    assert second.errors.of_kind?(:debt_account, :already_has_goal)

    nothing = debt_family.goals.new(goal_type: "debt", debt_account: create_loan(name: "Paid", owed: 0), target_date: Date.new(2027, 6, 1))
    assert_not nothing.valid?
    assert nothing.errors.of_kind?(:debt_account, :nothing_owed)
  end

  test "a debt goal points at a loan or credit card" do
    goal = debt_family.goals.new(goal_type: "debt", debt_account: checking, target_date: Date.new(2027, 6, 1))

    assert_not goal.valid?
    assert goal.errors.of_kind?(:debt_account, :must_be_debt)
  end

  test "a transfer toward a goal goes to its debt, else its first cash account, else nowhere" do
    loan = create_loan
    assert_equal loan, create_debt_goal(loan).transfer_account

    assert_equal checking, create_savings_goal("Trip").transfer_account

    brokerage = Account.create!(family: debt_family, name: "Brokerage", currency: "USD", balance: 1_000, accountable: Investment.new)
    assert_nil create_savings_goal("House", account: brokerage).transfer_account

    # The brokerage holds the larger share, so it is listed first; the
    # transfer still goes to the first cash account.
    mixed = debt_family.goals.create!(
      name: "Mixed", target_amount: 5_000, currency: "USD",
      goal_accounts: [ GoalAccount.new(account: brokerage, allocated_amount: 900), GoalAccount.new(account: checking, allocated_amount: 100) ]
    )
    assert_equal [ brokerage, checking ], mixed.listed_accounts
    assert_equal checking, mixed.transfer_account
  end

  # quarter-milestones (data)
  test "a quarter of the way to zero is celebrated once" do
    loan = create_loan(owed: 10_000)
    goal = create_debt_goal(loan)
    assert_nil goal.uncelebrated_quarter

    loan.update!(balance: 4_500)
    goal.reload
    assert_equal 2, goal.debt_quarters_passed
    assert_equal 2, goal.uncelebrated_quarter

    goal.celebrate_quarter!
    assert_nil goal.reload.uncelebrated_quarter
  end

  # acceptance-payoff-once: celebrated once, then completed and out of the order
  test "a paid-off debt goal is celebrated once, then completes and leaves the order" do
    first = create_debt_goal(create_loan(name: "First", owed: 1_000))
    second = create_debt_goal(create_loan(name: "Second", owed: 5_000))
    first.debt_account.update!(balance: 0)
    first.reload

    assert first.payoff_moment_due?
    assert_equal :paid_off, first.status
    assert first.celebrate_payoff!

    first.reload
    assert first.completed?
    assert_nil first.position
    assert_equal Date.current, first.paid_off_on
    assert_equal Money.new(1_000, "USD"), first.current_balance_money
    assert_not first.payoff_moment_due?
    assert_not first.celebrate_payoff!
    assert_equal second, Goal::Order.new(debt_family.reload).top_goal
  end

  test "the paid-off day is the day after the debt last owed something" do
    loan = create_loan(owed: 1_000)
    goal = create_debt_goal(loan)
    loan.balances.create!(date: Date.new(2027, 1, 6), balance: 300, currency: "USD")
    loan.balances.create!(date: Date.new(2027, 1, 7), balance: 0, currency: "USD")
    loan.update!(balance: 0)

    assert_equal Date.new(2027, 1, 7), goal.reload.debt_paid_off_on
  end
end
