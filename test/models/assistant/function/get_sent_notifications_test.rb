require "test_helper"

class Assistant::Function::GetSentNotificationsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::GetSentNotifications.new(@user)
  end

  test "is offered to the assistant" do
    assert_includes Assistant.function_classes(@user), Assistant::Function::GetSentNotifications
  end

  test "names last week's Category off pace and how far behind it was" do
    last_week = Date.current.beginning_of_week(:monday) - 1.week + 1
    told(last_week, "kind" => "category_off_pace", "ids" => [ "c1" ], "names" => [ "Dining" ], "currency" => "USD", "path" => "/budgets/x",
      "categories" => [ { "id" => "c1", "name" => "Dining", "verdict" => "slow_down", "behind" => "56.67", "weeks_behind" => 3 } ])

    sent = @function.call({ "weeks" => 2 })[:notifications].sole
    assert_equal last_week.beginning_of_week(:monday), sent[:week_starting]
    assert_equal "category_off_pace", sent[:kind]
    assert_equal [ { name: "Dining", verdict: "slow_down", behind: "$56.67", weeks_behind: 3 } ], sent[:categories]
  end

  test "keeps the amount the lock screen left out" do
    told(Date.current, "kind" => "extra_money", "goal_name" => "Italy", "amount" => "400.0", "currency" => "USD", "path" => "/goals/x")

    sent = @function.call({})[:notifications].sole
    assert_equal({ kind: "extra_money", words: "Extra money to put toward Italy", goal: "Italy", amount: "$400.00" }, sent.except(:sent_at, :week_starting))
  end

  test "says when each notification went, in the phone's time zone" do
    travel_to Time.utc(2026, 11, 17, 8, 30) do
      told(Date.new(2026, 11, 17), "kind" => "way_over", "ids" => [ "c1" ], "names" => [ "Dining" ], "path" => "/budgets/x")

      assert_equal "2026-11-17T03:30:00-05:00", @function.call({})[:notifications].sole[:sent_at]
    end
  end

  test "names the accounts whose statements were ready to upload" do
    told(Date.current, "kind" => "statements_to_upload", "names" => [ "Checking" ], "month" => "2026-11-01", "path" => "/account_statements")

    sent = @function.call({})[:notifications].sole
    assert_equal({ kind: "statements_to_upload", words: "Statements ready to upload: Checking", names: [ "Checking" ] }, sent.except(:sent_at, :week_starting))
  end

  test "leaves out a notification the night still holds" do
    told(Date.current, "kind" => "way_over", "ids" => [ "c1" ], "names" => [ "Dining" ], "path" => "/budgets/x").update!(delivered_at: nil)

    assert_empty @function.call({})[:notifications]
  end

  test "reads only the user's own records" do
    told(Date.current, "kind" => "way_over", "ids" => [ "c1" ], "names" => [ "Dining" ], "path" => "/budgets/x")

    assert_empty Assistant::Function::GetSentNotifications.new(users(:family_member)).call({})[:notifications]
  end

  private
    def told(sent_on, item)
      @user.daily_notifications.create!(sent_on: sent_on, time_zone: "America/New_York", kind: item["kind"], item: item, delivered_at: Time.current)
    end
end
