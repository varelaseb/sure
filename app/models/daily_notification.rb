# The day's one notification for a user (docs/specs/spending-notifications.spec.html).
# A row is written every day at the send hour, even with nothing to tell: the
# send-hour trial counts from the first one, and Behind on savings compares
# with the goals behind at the last one. Only a row with items is sent.
class DailyNotification < ApplicationRecord
  belongs_to :user
  has_many :push_deliveries, dependent: :destroy

  # The trial alternates these a week at a time, then keeps the one whose
  # notifications were opened the larger share of; the first on a tie.
  TRIAL_HOURS = [ 8, 14 ].freeze
  TRIAL_WEEKS = 8
  # A day's notification still undelivered this long after its hour is stale.
  SEND_WINDOW = 2.hours

  # Most urgent first: the notification leads with the first row that holds.
  # Another feature adds its notification by adding its row here.
  ROWS = [
    DailyNotification::WayOver,
    DailyNotification::PaymentDue,
    DailyNotification::OffPace,
    DailyNotification::CategoriesOffPace,
    DailyNotification::StatementsToUpload,
    DailyNotification::BehindOnSavings,
    DailyNotification::ExtraMoney,
    DailyNotification::WeeklyRecap
  ].freeze

  # How long the day's notification waits for the assistant to word its
  # advice rows before it goes in Sure's plain words (#writer-fallback).
  WORDING_WAIT = 5.minutes

  scope :told, -> { where("jsonb_array_length(daily_notifications.items) > 0") }

  class << self
    # Writes and sends the user's notification when its send hour has come in
    # the phone's time zone and today's is not written yet.
    def send_due!(user, now: Time.current)
      return unless user.active? && user.preview_features_enabled? && WebPushSubscription.channel_ready?

      subscriptions = user.web_push_subscriptions.includes(:session, :user).select(&:eligible?)
      return if subscriptions.empty?

      zone = time_zone_for(user)
      local = now.in_time_zone(zone)
      today = local.to_date
      hour = send_hour_for(user, today)
      return unless local.hour == hour
      return if user.daily_notifications.exists?(sent_on: today)

      notification = Time.use_zone(zone) { build_for(user, today, hour: hour, zone: zone) }
      notification.save!
      if notification.told?
        DailyNotification::Wording.start(notification) || notification.deliver!
      end
      notification
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # The phone's time zone as it was when it last opened Sure: the zone its
    # session last reported, from the most recently active phone of the user.
    def time_zone_for(user)
      name = Session.where(id: user.web_push_subscriptions.select(:session_id))
        .where("sessions.data ? 'time_zone'")
        .order(updated_at: :desc)
        .pick(Arel.sql("sessions.data->>'time_zone'"))
      (name && ActiveSupport::TimeZone[name]) || user.family.resolved_time_zone
    end

    def send_hour_for(user, date)
      earlier = user.daily_notifications.where(sent_on: ...date)
      first = earlier.minimum(:sent_on) || date
      week = (date - first).to_i / 7
      return TRIAL_HOURS[week % TRIAL_HOURS.size] if week < TRIAL_WEEKS

      TRIAL_HOURS.max_by { |hour| [ opened_share(earlier.where(send_hour: hour)), -TRIAL_HOURS.index(hour) ] }
    end

    private
      def opened_share(notifications)
        told = notifications.told
        sent = told.count
        sent.zero? ? 0 : told.where.not(opened_at: nil).count.fdiv(sent)
      end

      def build_for(user, today, hour:, zone:)
        earlier = user.daily_notifications.where(sent_on: ...today)
        rows = ROWS.map { |row| row.new(user: user, today: today, earlier: earlier) }
        new(user: user, sent_on: today, send_hour: hour, time_zone: zone.tzinfo.name,
          items: rows.filter_map(&:item), **rows.map(&:remembered).reduce({}, :merge))
      end
  end

  def told?
    items.any?
  end

  # Sends it to each of the user's phones that can still receive it; once
  # only, whether the assistant worded it, failed, or ran out of time.
  def deliver!
    with_lock do
      next if delivered?

      user.web_push_subscriptions.includes(:session, :user).select(&:eligible?).each do |subscription|
        PushDelivery.for_daily_notification(subscription, self)
      end
      update!(delivered_at: Time.current)
    end
    PushDelivery.enqueue_daily_deliveries(self)
  end

  def delivered?
    delivered_at.present?
  end

  def advice_items
    items.select { |item| row_for(item).advice? }
  end

  def opened!
    update!(opened_at: Time.current) unless opened_at
  end

  # What each row tells, in the lock screen's words: never an amount or a balance.
  def lines = items.map { |item| row_for(item).line(item) }

  # Lock-screen text: the leading row as the title, the rest under it.
  def payload
    {
      title: lines.first,
      body: lines.drop(1).join("\n"),
      tag: "daily-notification-#{sent_on.iso8601}",
      data: { path: items.first["path"], opened: signed_id(purpose: :opened, expires_in: 30.days) }
    }
  end

  private
    def row_for(item)
      ROWS.find { |row| row.kind == item["kind"] }
    end
end
