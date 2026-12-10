require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class SendDailyNotificationsJobTest < ActiveJob::TestCase
  include WebPushTestHelper

  test "checks each user with a phone, and one failure does not stop the rest" do
    admin = users(:family_admin)
    member = users(:family_member)
    register_web_push(user: admin, endpoint: "https://fcm.googleapis.com/fcm/send/admin")
    register_web_push(user: member, endpoint: "https://fcm.googleapis.com/fcm/send/member")

    checked = []
    DailyNotification.stubs(:send_due!).with do |user, **|
      checked << user.id
      raise "bad data" if user.id == admin.id
      true
    end

    SendDailyNotificationsJob.perform_now

    assert_equal [ admin.id, member.id ].sort, checked.sort
  end
end
