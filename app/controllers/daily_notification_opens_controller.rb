# The service worker reports a pressed daily notification here, so the
# send-hour trial can compare how often each hour's notifications are opened.
# The signed id in the notification is the only credential: the press may
# come while the session is gone, and the service worker holds no CSRF token.
class DailyNotificationOpensController < ApplicationController
  skip_authentication
  skip_forgery_protection

  def create
    DailyNotification.find_signed(params[:token].to_s, purpose: :opened)&.opened!
    head :no_content
  end
end
