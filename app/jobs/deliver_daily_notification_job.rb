# The day's notification goes once WORDING_WAIT has passed, in Sure's plain
# words for any advice row the assistant has not worded by then
# (docs/specs/spending-notifications.spec.html#writer-fallback).
class DeliverDailyNotificationJob < ApplicationJob
  queue_as :high_priority

  def perform(notification)
    notification.deliver!
  end
end
