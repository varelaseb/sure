require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

class Goals::CardComponentTest < ViewComponent::TestCase
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
  end

  test "a debt goal paid off on its target month says only the target" do
    loan = create_loan(owed: 10_000)
    pay_monthly(loan, 2_500)
    goal = create_debt_goal(loan, target: Date.new(2027, 4, 1))

    render_inline Goals::CardComponent.new(goal: goal)

    assert_selector "p", exact_text: I18n.t("goals.goal_card.target", target: "Apr 2027")
  end

  test "Home's ring reads a paid-off debt as done and a debt with no plan as needing attention" do
    loan = create_loan(owed: 10_000)
    goal = create_debt_goal(loan)
    assert_equal :warning, Goals::CardComponent.ring_tone(goal)

    loan.update!(balance: 0)
    goal = Goal.find(goal.id)
    assert_equal :paid_off, goal.status
    assert_equal :success, Goals::CardComponent.ring_tone(goal)
    assert_equal 100, goal.progress_percent
  end

  test "a debt goal's quarter marks fill as it passes them" do
    loan = create_loan(owed: 10_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 2_400)
    component = Goals::CardComponent.new(goal: goal.reload)

    assert_equal [ true, true, true ], Goals::CardComponent::QUARTER_MARKS.map { |mark| component.quarter_passed?(mark) }
    assert_equal 76, component.progress_percent
  end

  test "only the goals in the order carry move buttons, and a disabled one cannot move" do
    goal = create_debt_goal(create_loan(owed: 10_000))
    pay_monthly(goal.debt_account, 1_000)

    render_inline Goals::CardComponent.new(goal: goal, place: 1, top: true, can_move_up: false, can_move_down: true)
    assert_selector "button[aria-label='#{I18n.t("goals.goal_card.move_up")}'][disabled]"
    assert_selector "button[aria-label='#{I18n.t("goals.goal_card.move_down")}']:not([disabled])"

    render_inline Goals::CardComponent.new(goal: goal)
    assert_no_selector "button[aria-label='#{I18n.t("goals.goal_card.move_up")}']"
  end

  test "the card's accessible name carries its status and progress" do
    goal = create_debt_goal(create_loan(name: "Visa", owed: 10_000))

    render_inline Goals::CardComponent.new(goal: goal)

    assert_selector "a[aria-label='Visa, #{I18n.t("goals.status.behind")}, #{I18n.t("goals.goal_card.aria_paid_down", percent: 0)}']"
  end
end
