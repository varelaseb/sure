# Runs every quarter hour; each user's notification goes on the first run in
# its send hour, in the phone's time zone (DailyNotification.send_due!).
class SendDailyNotificationsJob < ApplicationJob
  queue_as :scheduled

  def perform
    now = Time.current
    User.where(active: true, id: WebPushSubscription.select(:user_id)).includes(:family).find_each do |user|
      DailyNotification.send_due!(user, now: now)
    rescue StandardError => e
      # One family's bad data must not hold back everyone else's notification.
      Rails.error.report(e, handled: true, context: { user_id: user.id })
    end
  end
end
