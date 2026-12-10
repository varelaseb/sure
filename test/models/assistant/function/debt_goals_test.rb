require "test_helper"

# The assistant reads and changes debt goals, the order, and the debt strategy
# as Goals does (goals spec #assistant-goals, #strategy-where).
class Assistant::Function::DebtGoalsTest < ActiveSupport::TestCase
  include DebtGoalsTestHelper

  setup do
    @user = users(:empty)
  end

  test "get_goals names the first debt goal's loan and the month it is paid off in" do
    first = create_debt_goal(davivienda = create_loan(name: "Davivienda", owed: 3_000))
    second = create_debt_goal(create_card(name: "Visa", owed: 2_000))
    pay_monthly(davivienda, 1_000)
    pay_monthly(second.debt_account, 500)
    debt_family.update!(debt_strategy: "my_order")

    result = call("get_goals")
    goals = result[:goals]

    assert_equal [ "Davivienda", "Visa" ], goals.first(2).map { |goal| goal[:debt_account_name] }
    assert_equal [ 1, 2 ], goals.first(2).map { |goal| goal[:place] }
    plan = Goal::PayoffPlan.new(debt_family)
    assert_equal plan.projection_for(first).paid_off_in.strftime("%Y-%m"), goals.first[:paid_off_in]
    assert_equal plan.debt_free_in.strftime("%Y-%m"), result[:debt_free_in]
    assert_equal "my_order", result[:debt_strategy]
    assert_equal first.target_month.strftime("%Y-%m"), goals.first[:target_month]
    assert_equal first.debt_owed_money.format, goals.first[:owed_formatted]
  end

  test "get_goals says when no planned bill pays a debt goal to zero" do
    create_debt_goal(create_loan(owed: 3_000))

    goal = call("get_goals")[:goals].first

    assert_equal "behind", goal[:status]
    assert_equal Assistant::Function::GetGoals::NO_PAYOFF, goal[:paid_off_in]
  end

  test "create_goal adds a debt goal on a loan with its target month, last in the order" do
    create_savings_goal("Trip")
    loan = create_loan(name: "Bancolombia", owed: 4_000)

    result = call("create_goal", "goal_type" => "debt", "debt_account_name" => "Bancolombia", "target_month" => "2027-05")

    assert result[:success], result[:message]
    goal = debt_family.goals.find(result[:goal_id])
    assert_equal [ loan, Date.new(2027, 5, 1) ], [ goal.debt_account, goal.target_month ]
    assert_equal "Bancolombia", ordered_names.last
    assert_equal 2, result[:place]
  end

  test "create_goal names the debts it can pick when the name matches none" do
    create_loan(name: "Bancolombia", owed: 4_000)

    result = call("create_goal", "goal_type" => "debt", "debt_account_name" => "Nope", "target_month" => "2027-05")

    assert_equal "unknown_debt", result[:error]
    assert_equal [ "Bancolombia" ], result[:available_debts].map { |debt| debt[:name] }
  end

  test "update_goal_order puts the second goal first" do
    debt_family.update!(debt_strategy: "my_order")
    create_debt_goal(create_loan(name: "Davivienda"))
    second = create_debt_goal(create_card(name: "Visa"))

    result = call("update_goal_order", "goal_id" => second.id, "place" => 1)

    assert result[:success], result[:message]
    assert_equal [ "Visa", "Davivienda" ], ordered_names
  end

  test "on highest rate first a debt goal does not pass another, and nothing moves" do
    create_debt_goal(create_loan(name: "Davivienda", rate: 30))
    low = create_debt_goal(create_card(name: "Visa", apr: 10))

    result = call("update_goal_order", "goal_id" => low.id, "place" => 1)

    assert_equal "blocked_by_strategy", result[:error]
    assert_equal [ "Davivienda", "Visa" ], ordered_names
    assert_equal "highest_rate", debt_family.reload.debt_strategy
  end

  test "update_goal_order sets my order and moves the goal in one call" do
    create_debt_goal(create_loan(name: "Davivienda", rate: 30))
    low = create_debt_goal(create_card(name: "Visa", apr: 10))

    result = call("update_goal_order", "debt_strategy" => "my_order", "goal_id" => low.id, "place" => 1)

    assert result[:success], result[:message]
    assert_equal "my_order", debt_family.reload.debt_strategy
    assert_equal [ "Visa", "Davivienda" ], ordered_names
  end

  test "a move writes the goals' new places to the change log" do
    debt_family.update!(debt_strategy: "my_order")
    create_debt_goal(create_loan(name: "Davivienda"))
    second = create_debt_goal(create_card(name: "Visa"))
    caller = Assistant::FunctionToolCaller.new([ Assistant::Function::UpdateGoalOrder.new(@user) ])
    request = Provider::LlmConcept::ChatFunctionRequest.new(
      id: "call_1", call_id: "call_1", function_name: "update_goal_order",
      function_args: { goal_id: second.id, place: 1 }.to_json
    )

    log = capture_log { caller.fulfill_requests([ request ], message: messages(:chat1_user)) }

    visa = log.lines.find { |line| line.include?(Assistant::ChangeLog::LOG_TAG) && line.include?("Visa") }
    assert visa, log
    assert_equal({ "before" => 2, "after" => 1 }, JSON.parse(visa.split(Assistant::ChangeLog::LOG_TAG, 2).last).dig("values", "position"))
  end

  test "update_goal changes a debt goal's target month" do
    goal = create_debt_goal(create_loan)

    result = call("update_goal", "goal_id" => goal.id, "target_date" => "2028-02")

    assert result[:success], result[:message]
    assert_equal Date.new(2028, 2, 1), goal.reload.target_month
  end

  private
    def call(tool, params = {})
      Assistant.function_classes(@user).find { |fn| fn.name == tool }.new(@user).call(params)
    end

    def capture_log
      io = StringIO.new
      original = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(io)
      yield
      io.string
    ensure
      Rails.logger = original
    end
end
