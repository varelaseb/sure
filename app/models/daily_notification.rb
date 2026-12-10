# One notification Sure sent a user, on its own trigger
# (docs/specs/spending-notifications.spec.html#set-when), kept as the record
# the assistant reads (#set-record). A row of ROWS decides when its trigger
# fires and what each notification tells.
class DailyNotification < ApplicationRecord
  belongs_to :user
  has_many :push_deliveries, dependent: :destroy

  # Day triggers fire in this hour, and night holds every notification until
  # it, in the phone's time zone (#when-morning, #when-night).
  MORNING_HOUR = 8
  NIGHT_HOUR = 22
  # A push still unsent this long after its notification went is stale.
  SEND_WINDOW = 2.hours

  # The set table: another feature adds its notification by adding its row here.
  ROWS = [
    DailyNotification::WayOver,
    DailyNotification::PaymentDue,
    DailyNotification::OffPace,
    DailyNotification::CategoryOffPace,
    DailyNotification::StatementsToUpload,
    DailyNotification::BehindOnSavings,
    DailyNotification::ExtraMoney,
    DailyNotification::WeeklyRecap
  ].freeze

  # How long a notification waits for the assistant to word its advice
  # before it goes in Sure's plain words (#writer-fallback).
  WORDING_WAIT = 5.minutes

  scope :unsettled, -> { where(settled_at: nil) }
  # Sent means delivered: a notification still held or waiting for its words was not sent.
  scope :delivered, -> { where.not(delivered_at: nil) }

  class << self
    # Writes a notification for each trigger that has fired, night or day, so
    # each row settles what it told as it goes. At night each one is held;
    # the first run from 8 am sends what the night held. Returns the
    # notifications written.
    def send_due!(user, now: Time.current)
      return [] unless user.active? && user.preview_features_enabled? && WebPushSubscription.channel_ready?
      return [] if user.web_push_subscriptions.includes(:session, :user).none?(&:eligible?)

      zone = time_zone_for(user)
      local = now.in_time_zone(zone)

      with_lock_for(user) do
        Time.use_zone(zone) do
          deliver_held(user, local) unless night?(local)
          ROWS.flat_map { |row| fire(row, user, local, zone) }
        end
      end || []
    end

    def night?(local)
      local.hour >= NIGHT_HOUR || local.hour < MORNING_HOUR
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

    private
      def fire(row, user, local, zone)
        today = local.to_date
        if row.morning?
          return [] unless local.hour == MORNING_HOUR
          return [] if user.daily_notifications.exists?(kind: row.kind, sent_on: today)
        end

        row.new(user: user, today: today).items.map do |item|
          notification = user.daily_notifications.create!(kind: row.kind, item: item, sent_on: today, time_zone: zone.tzinfo.name)
          DailyNotification::Wording.start(notification) || notification.deliver!
          notification
        end
      end

      # What the night held: written at night, or by day and still waiting
      # for its words when night came.
      def deliver_held(user, local)
        morning = local.change(hour: MORNING_HOUR)
        user.daily_notifications.where(delivered_at: nil, created_at: (morning - 1.day)...morning).order(:created_at).each(&:deliver!)
      end

      # Two runs for one user at once would each send what the other sends.
      def with_lock_for(user)
        key = Zlib.crc32("daily_notification:#{user.id}")
        return unless connection.select_value(sanitize_sql_array([ "SELECT pg_try_advisory_lock(?)", key ]))

        begin
          yield
        ensure
          connection.execute(sanitize_sql_array([ "SELECT pg_advisory_unlock(?)", key ]))
        end
      end
  end

  # Sends it to each of the user's phones that can still receive it; once
  # only, whether the assistant worded it, failed, or ran out of time. At
  # night it is held for the morning's DailyNotification.send_due!.
  def deliver!
    return if self.class.night?(Time.current.in_time_zone(time_zone))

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

  def row
    ROWS.find { |row| row.kind == kind }
  end

  def advice?
    row&.advice? || false
  end

  def settle!
    update!(settled_at: Time.current)
  end

  # Lock-screen text: what it tells, never an amount or a balance.
  def payload
    { title: row.line(item), body: "", tag: "daily-notification-#{id}", data: { path: item["path"] } }
  end
end
