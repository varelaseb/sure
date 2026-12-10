require "test_helper"

class Assistant::Function::UpdateGoalTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @goal = goals(:vacation_italy)
  end

  test "get_goals lists the family's goals" do
    names = Assistant::Function::GetGoals.new(@user).call[:goals].map { |goal| goal[:name] }

    assert_includes names, "Vacation in Italy"
    assert_includes names, "Paid-off car"
  end

  test "changes the target and date" do
    date = Date.current + 200

    result = call_tool("target_amount" => 6000, "target_date" => date.iso8601)

    assert result[:success], result[:message]
    @goal.reload
    assert_equal [ 6000, date ], [ @goal.target_amount, @goal.target_date ]
  end

  test "an empty target_date clears it" do
    call_tool("target_date" => "")

    assert_nil @goal.reload.target_date
  end

  test "moves the goal through its states" do
    assert call_tool("event" => "pause")[:success]
    assert @goal.reload.paused?

    result = call_tool("event" => "pause")
    assert_equal "update_failed", result[:error]
  end

  test "replaces the funding accounts as the edit form does" do
    result = call_tool("linked_account_names" => [ accounts(:depository).name ], "earmarks" => { accounts(:depository).name => 1500 })

    assert result[:success], result[:message]
    links = @goal.reload.goal_accounts.to_a
    assert_equal [ accounts(:depository).id ], links.map(&:account_id)
    assert_equal 1500, links.first.allocated_amount
  end

  test "earmarks alone change a kept account's reservation" do
    goal = goals(:emergency_fund)

    result = Assistant::Function::UpdateGoal.new(@user).call(
      "goal_id" => goal.id, "earmarks" => { accounts(:depository).name => 1200 }
    )

    assert result[:success], result[:message]
    assert_equal 1200, goal.goal_accounts.find_by(account: accounts(:depository)).allocated_amount
  end

  test "an unknown or unlinked funding account is refused" do
    assert_equal "unknown_accounts", call_tool("linked_account_names" => [ "Nope" ])[:error]
    assert_equal "earmark_not_linked", call_tool("linked_account_names" => [ accounts(:depository).name ], "earmarks" => { "Other" => 5 })[:error]
    assert_equal "no_linked_accounts", call_tool("linked_account_names" => [])[:error]
    assert_equal 2, @goal.reload.goal_accounts.count
  end

  test "a bad amount or event is refused before anything saves" do
    assert_equal "invalid_target_amount", call_tool("target_amount" => 0, "name" => "X")[:error]
    assert_equal "invalid_event", call_tool("event" => "delete")[:error]
    assert_equal "Vacation in Italy", @goal.reload.name
  end

  private
    def call_tool(params)
      Assistant::Function::UpdateGoal.new(@user).call({ "goal_id" => @goal.id }.merge(params))
    end
end
