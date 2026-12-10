require "test_helper"

class DailyNotificationOpensControllerTest < ActionDispatch::IntegrationTest
  setup do
    @notification = users(:family_admin).daily_notifications.create!(
      sent_on: Date.current, send_hour: 8, time_zone: "UTC",
      items: [ { "kind" => "payment_due", "bills" => [], "path" => "/bills" } ]
    )
  end

  test "a press with the notification's signed id is recorded without a session" do
    post daily_notification_opens_path, params: { token: @notification.payload[:data][:opened] }, as: :json

    assert_response :no_content
    assert_not_nil @notification.reload.opened_at
  end

  test "a forged or missing token records nothing" do
    [ @notification.id, "", nil ].each do |token|
      post daily_notification_opens_path, params: { token: token }, as: :json
      assert_response :no_content
    end
    assert_nil @notification.reload.opened_at
  end
end
