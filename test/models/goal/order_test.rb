require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

class Goal::OrderTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  # acceptance-new-last
  test "a new goal goes last" do
    create_savings_goal("Trip")
    create_savings_goal("House")
    create_debt_goal(create_card(name: "Visa"))

    assert_equal %w[Trip House Visa], ordered_names
  end

  # acceptance-move-up
  test "moving a debt goal up past a savings goal makes it the top goal" do
    create_savings_goal("Trip")
    loan = create_debt_goal(create_loan(name: "Davivienda"))

    assert Goal::Order.new(debt_family).move_up(loan)
    assert_equal %w[Davivienda Trip], ordered_names
    assert_equal loan, Goal::Order.new(debt_family.reload).top_goal
  end

  # acceptance-highest-rate: an EA rate and an APR compare by the month's rate they give
  test "on highest rate first debt goals are ordered by their month's rate" do
    assert_equal "highest_rate", debt_family.debt_strategy
    create_debt_goal(create_card(name: "Visa", currency: "CAD", apr: 24))
    create_debt_goal(create_loan(name: "Davivienda", currency: "COP", rate: 30, stated_as: "ea"))

    assert_equal %w[Davivienda Visa], ordered_names
  end

  test "on highest rate first a debt goal passes only savings goals, and a debt with no rate comes last" do
    create_debt_goal(create_loan(name: "No rate"))
    low = create_debt_goal(create_card(name: "Low", apr: 12))
    create_savings_goal("Trip")
    create_debt_goal(create_card(name: "High", apr: 24))

    assert_equal [ "High", "Low", "Trip", "No rate" ], ordered_names
    assert_not Goal::Order.new(debt_family).move_up(low)
    assert_equal [ "High", "Low", "Trip", "No rate" ], ordered_names
  end

  test "a rate change reorders debt goals at once" do
    create_debt_goal(create_card(name: "High", apr: 24))
    low = create_debt_goal(create_card(name: "Low", apr: 12))

    low.debt_account.accountable.update!(apr: 30)

    assert_equal %w[Low High], ordered_names
  end

  # acceptance-my-order
  test "on my order the owner moves a lower-rate debt goal first" do
    create_debt_goal(create_card(name: "High", apr: 24))
    low = create_debt_goal(create_card(name: "Low", apr: 12))
    order = Goal::Order.new(debt_family)

    order.debt_strategy = "my_order"
    assert_equal %w[High Low], ordered_names

    assert Goal::Order.new(debt_family.reload).move_up(low)
    assert_equal %w[Low High], ordered_names
  end

  test "a paused goal leaves the order and goes last when resumed" do
    trip = create_savings_goal("Trip")
    create_savings_goal("House")

    trip.pause!
    assert_nil trip.reload.position
    assert_equal %w[House], ordered_names

    trip.resume!
    assert_equal %w[House Trip], ordered_names
  end

  test "an unknown debt strategy is refused" do
    assert_raises(ArgumentError) { Goal::Order.new(debt_family).debt_strategy = "lowest_balance" }
  end
end
