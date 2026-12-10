# Runs every quarter hour, so each notification goes soon after its trigger
# fires, a day trigger on the run in its morning hour, and what the night
# held on the first run from 8 am, in the phone's time zone
# (DailyNotification.send_due!).
class SendDailyNotificationsJob < ApplicationJob
  queue_as :scheduled

  def perform
    now = Time.current
    User.where(active: true, id: WebPushSubscription.select(:user_id)).includes(:family).find_each do |user|
      DailyNotification.send_due!(user, now: now)
    rescue StandardError => e
      # One family's bad data must not hold back everyone else's notifications.
      Rails.error.report(e, handled: true, context: { user_id: user.id })
    end
  end
end
