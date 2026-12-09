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
