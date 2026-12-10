require "test_helper"

class Assistant::Function::GetSpendingPaceTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::GetSpendingPace.new(@user)
  end

  test "is offered to the assistant" do
    assert_includes Assistant.function_classes(@user), Assistant::Function::GetSpendingPace
  end

  test "names the week the month's pace turned Slow down and how far behind it was" do
    result = @function.call({})

    month = result[:months].sole
    changes = month[:verdict_changes]
    assert_equal %w[on_pace slow_down], changes.map { |change| change[:verdict] }

    slow_down = changes.last
    assert_equal "month", slow_down[:scope]
    assert_equal pace_verdicts(:slow_down).week_start_date, slow_down[:week_starting]
    assert_equal "$820.00", slow_down[:behind]
    assert_equal 2, slow_down[:weeks_behind]
  end

  test "names a line's changes by its category" do
    pace_verdicts(:slow_down).update!(category: categories(:food_and_drink))

    change = @function.call({})[:months].sole[:verdict_changes].last
    assert_equal categories(:food_and_drink).name, change[:scope]
  end

  test "reads no other family's records" do
    other = Assistant::Function::GetSpendingPace.new(users(:empty))

    assert_empty other.call({})[:months]
  end
end
