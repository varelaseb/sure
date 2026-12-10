require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class DeliverInsightNotificationJobWebPushTest < ActiveJob::TestCase
  include WebPushTestHelper

  setup do
    @user = users(:family_admin)
    enable_web_push_preview(@user)
    @subscription = register_web_push(user: @user)
    @notification = @user.daily_notifications.create!(
      sent_on: Date.current, send_hour: 8, time_zone: "UTC",
      items: [ { "kind" => "payment_due", "bills" => [ { "name" => "Rent", "short_account" => nil } ], "path" => "/bills" } ]
    )
    WebPush::Client.stubs(:configured?).returns(true)
    @client = mock
    WebPush::Client.stubs(:new).returns(@client)
  end

  test "enqueues only once for a subscription and day's notification" do
    2.times do
      assert_no_enqueued_jobs { PushDelivery.for_daily_notification(@subscription, @notification) }
    end
    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      2.times { PushDelivery.enqueue_daily_deliveries(@notification) }
    end
    assert_equal 1, PushDelivery.where(subscription: @subscription, daily_notification: @notification).count
  end

  test "insights are not sent to browsers" do
    assert_no_difference -> { PushDelivery.count } do
      PushDelivery.record_for_insight!(insights(:cash_flow_warning))
    end
  end

  test "an enqueue failure is recovered by the recovery sweep" do
    DeliverInsightNotificationJob.stubs(:perform_later).returns(false)
    delivery = enqueue_delivery
    assert_equal "enqueue_failed", delivery.reload.status
    delivery.update_columns(created_at: 2.days.ago)
    DeliverInsightNotificationJob.unstub(:perform_later)
    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      RecoverPushDeliveriesJob.perform_now
    end
    assert_equal "pending", delivery.reload.status
    @client.expects(:deliver).returns(:accepted)
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    assert_equal "accepted", delivery.reload.status
  end

  test "delivers the day's notification with the page it opens" do
    delivery = enqueue_delivery
    @client.expects(:deliver).with do |subscription:, payload:|
      subscription.id == @subscription.id &&
        payload[:title] == "Payment due tomorrow: Rent" &&
        payload[:data][:path] == "/bills" &&
        DailyNotification.find_signed(payload[:data][:opened], purpose: :opened) == @notification
    end.returns(:accepted)
    2.times { DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id) }
    assert_equal "accepted", delivery.reload.status
  end

  test "a day's notification still undelivered after its send window is not delivered" do
    delivery = enqueue_delivery
    @client.expects(:deliver).never
    travel DailyNotification::SEND_WINDOW + 1.minute do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    end
    assert_equal "skipped", delivery.reload.status
  end

  test "preview opt out after enqueue prevents delivery" do
    delivery = enqueue_delivery
    @user.update!(preferences: {})
    @client.expects(:deliver).never
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
  end

  test "deactivating the user after enqueue prevents delivery" do
    delivery = enqueue_delivery
    @user.update_column(:active, false)
    @client.expects(:deliver).never
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
  end

  test "expired revoked or replaced sessions cannot receive a queued notification" do
    delivery = enqueue_delivery
    @client.expects(:deliver).never
    @subscription.session.update_columns(updated_at: 31.days.ago)
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    @subscription.session.touch
    attributes = @subscription.attributes.symbolize_keys.slice(:endpoint, :p256dh, :auth)
    register_web_push(user: users(:family_member), **attributes)
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
  end

  test "self hosted mode delivers browser push independently of APNs restrictions" do
    Rails.application.config.stubs(:app_mode).returns("self_hosted".inquiry)
    delivery = enqueue_delivery
    @client.expects(:deliver).returns(:accepted)
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    assert_equal "accepted", delivery.reload.status
  end

  test "gone subscriptions are removed after provider rejection" do
    delivery = enqueue_delivery
    @client.expects(:deliver).returns(:gone)
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    assert_not WebPushSubscription.exists?(@subscription.id)
  end

  test "transient failures schedule a bounded retry without marking accepted" do
    delivery = enqueue_delivery
    @client.expects(:deliver).raises(WebPush::Client::TransientError)
    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    end
    assert_not_equal "accepted", delivery.reload.status
  end

  test "five transient provider attempts fail terminally and cannot replay" do
    delivery = enqueue_delivery
    clear_enqueued_jobs
    @client.expects(:deliver).raises(WebPush::Client::TransientError).times(5)

    assert_performed_jobs 5, only: DeliverInsightNotificationJob do
      perform_enqueued_jobs only: DeliverInsightNotificationJob do
        DeliverInsightNotificationJob.perform_later(push_delivery_id: delivery.id)
      end
    end

    assert_equal "failed", delivery.reload.status
    assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      RecoverPushDeliveriesJob.perform_now
      PushDelivery.enqueue_daily_deliveries(@notification)
    end
    assert_equal "failed", delivery.reload.status
  end

  test "recovered jobs share the provider attempt budget with the interrupted retry chain" do
    delivery = enqueue_delivery
    @client.expects(:deliver).raises(WebPush::Client::TransientError).times(5)
    original_job = DeliverInsightNotificationJob.new(push_delivery_id: delivery.id)
    4.times { original_job.perform_now }
    clear_enqueued_jobs

    travel 16.minutes do
      assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
      end
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    end

    assert_equal "failed", delivery.reload.status
    assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      RecoverPushDeliveriesJob.perform_now
    end
  end

  test "an interrupted provider call consumes its durable attempt before recovery" do
    delivery = enqueue_delivery
    sequence = sequence("provider calls")
    @client.expects(:deliver).raises(RuntimeError, "Worker interrupted").once.in_sequence(sequence)
    @client.expects(:deliver).raises(WebPush::Client::TransientError).times(4).in_sequence(sequence)

    assert_raises(RuntimeError) do
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    end

    travel 16.minutes do
      RecoverPushDeliveriesJob.perform_now
      replacement_job = DeliverInsightNotificationJob.new(push_delivery_id: delivery.id)
      4.times { replacement_job.perform_now }
    end

    assert_equal "failed", delivery.reload.status
  end

  test "an in-flight attempt cannot be duplicated or reclaimed just because its queue claim is old" do
    delivery = enqueue_delivery
    delivery.update!(enqueued_at: 1.hour.ago)
    @client.expects(:deliver).once.with do |**_arguments|
      assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
        DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      end
      true
    end.returns(:accepted)

    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)

    assert_equal "accepted", delivery.reload.status
    assert_equal 1, delivery.provider_attempts
  end

  test "a gone response does not delete credentials refreshed during provider IO" do
    delivery = enqueue_delivery
    @client.expects(:deliver).with do |**_arguments|
      travel 1.second do
        register_web_push(user: @user, session: @subscription.session, endpoint: @subscription.endpoint)
      end
      true
    end.returns(:gone)

    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)

    assert WebPushSubscription.exists?(@subscription.id)
    assert_equal "rejected", delivery.reload.status
  end

  test "an abandoned pending claim is recovered after fifteen minutes" do
    delivery = enqueue_delivery
    clear_enqueued_jobs
    travel 16.minutes do
      assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
      end
      assert_equal "pending", delivery.reload.status
      assert_operator delivery.enqueued_at, :>, 1.minute.ago
      @client.expects(:deliver).returns(:accepted)
      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      assert_equal "accepted", delivery.reload.status
    end
  end

  test "recovery preserves a recent pending claim without queueing it twice" do
    delivery = enqueue_delivery
    assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
      RecoverPushDeliveriesJob.perform_now
    end
    assert_equal "pending", delivery.reload.status
  end

  test "an unclaimed pending delivery is recovered without waiting for the claim timeout" do
    delivery = PushDelivery.for_daily_notification(@subscription, @notification)
    assert_nil delivery.enqueued_at
    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      RecoverPushDeliveriesJob.perform_now
    end
    assert_equal "pending", delivery.reload.status
    assert_not_nil delivery.enqueued_at
  end

  test "recovery marks newly ineligible pending work skipped" do
    delivery = enqueue_delivery
    clear_enqueued_jobs
    @user.update!(preferences: {})
    @client.expects(:deliver).never
    travel 16.minutes do
      assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
        DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      end
    end
    assert_equal "skipped", delivery.reload.status
  end

  %w[accepted rejected failed skipped].each do |terminal_status|
    test "recovery and job replays preserve a terminal #{terminal_status} result" do
      delivery = enqueue_delivery
      clear_enqueued_jobs
      delivery.update!(status: terminal_status, enqueued_at: 1.day.ago)
      @client.expects(:deliver).never
      assert_no_enqueued_jobs only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
        PushDelivery.enqueue_daily_deliveries(@notification)
        DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      end
      assert_equal terminal_status, delivery.reload.status
    end
  end

  test "configuration removed after enqueue prevents delivery" do
    delivery = enqueue_delivery
    WebPush::Client.stubs(:configured?).returns(false)
    @client.expects(:deliver).never
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
  end

  test "configuration outages preserve pending attempts until recovery" do
    delivery = enqueue_delivery
    clear_enqueued_jobs
    WebPush::Client.stubs(:configured?).returns(false)
    @client.expects(:deliver).never
    DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
    assert_equal "pending", delivery.reload.status
    assert_equal 0, delivery.provider_attempts
    travel 16.minutes do
      assert_no_enqueued_jobs { RecoverPushDeliveriesJob.perform_now }
      assert_equal "pending", delivery.reload.status
      WebPush::Client.stubs(:configured?).returns(true)
      assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
        RecoverPushDeliveriesJob.perform_now
      end
    end
  end

  test "configuration outages preserve enqueue failures for later recovery" do
    DeliverInsightNotificationJob.stubs(:perform_later).returns(false)
    delivery = enqueue_delivery
    assert_equal "enqueue_failed", delivery.reload.status
    WebPush::Client.stubs(:configured?).returns(false)
    RecoverPushDeliveriesJob.perform_now
    assert_equal "enqueue_failed", delivery.reload.status
    WebPush::Client.stubs(:configured?).returns(true)
    DeliverInsightNotificationJob.unstub(:perform_later)
    assert_enqueued_jobs 1, only: DeliverInsightNotificationJob do
      RecoverPushDeliveriesJob.perform_now
    end
  end

  private
    def enqueue_delivery
      PushDelivery.for_daily_notification(@subscription, @notification)
      PushDelivery.enqueue_daily_deliveries(@notification)
      PushDelivery.find_by!(subscription: @subscription, daily_notification: @notification)
    end
end
