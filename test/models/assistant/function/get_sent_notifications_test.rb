require "test_helper"

class Assistant::Function::GetSentNotificationsTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @function = Assistant::Function::GetSentNotifications.new(@user)
  end

  test "is offered to the assistant" do
    assert_includes Assistant.function_classes(@user), Assistant::Function::GetSentNotifications
  end

  test "names last week's Categories off pace and how far behind each was" do
    last_week = Date.current.beginning_of_week(:monday) - 1.week + 1
    @user.daily_notifications.create!(
      sent_on: last_week, send_hour: 8, time_zone: "America/New_York",
      items: [ {
        "kind" => "categories_off_pace", "ids" => [ "c1" ], "names" => [ "Dining" ], "currency" => "USD", "path" => "/budgets/x",
        "categories" => [ { "id" => "c1", "name" => "Dining", "verdict" => "slow_down", "behind" => "56.67", "weeks_behind" => 3 } ]
      } ]
    )

    sent = @function.call({ "weeks" => 2 })[:notifications].sole
    assert_equal last_week.beginning_of_week(:monday), sent[:week_starting]
    told = sent[:told].sole
    assert_equal "categories_off_pace", told[:kind]
    assert_equal [ { name: "Dining", verdict: "slow_down", behind: "$56.67", weeks_behind: 3 } ], told[:categories]
  end

  test "keeps the amount the lock screen left out" do
    @user.daily_notifications.create!(
      sent_on: Date.current, send_hour: 8, time_zone: "America/New_York",
      items: [ { "kind" => "extra_money", "goal_name" => "Italy", "amount" => "400.0", "currency" => "USD", "path" => "/goals/x" } ]
    )

    told = @function.call({})[:notifications].sole[:told].sole
    assert_equal({ kind: "extra_money", words: "Extra money to put toward Italy", goal: "Italy", amount: "$400.00" }, told)
  end

  test "names the accounts whose statements were ready to upload" do
    @user.daily_notifications.create!(
      sent_on: Date.current, send_hour: 8, time_zone: "America/New_York",
      items: [ { "kind" => "statements_to_upload", "names" => [ "Checking" ], "month" => "2026-11-01", "path" => "/account_statements" } ]
    )

    told = @function.call({})[:notifications].sole[:told].sole
    assert_equal({ kind: "statements_to_upload", words: "Statements ready to upload: Checking", names: [ "Checking" ] }, told)
  end

  test "reads only the user's own records, and only the ones that told something" do
    @user.daily_notifications.create!(sent_on: Date.current, send_hour: 8, time_zone: "America/New_York")

    assert_empty @function.call({})[:notifications]
    assert_empty Assistant::Function::GetSentNotifications.new(users(:family_member)).call({})[:notifications]
  end
end
