# The day's one notification per user: what it told, at which hour, and
# whether it was opened. The send-hour trial reads its own history here.
class CreateDailyNotifications < ActiveRecord::Migration[8.1]
  def change
    create_table :daily_notifications, id: :uuid do |t|
      t.references :user, null: false, type: :uuid, foreign_key: { on_delete: :cascade }, index: false
      t.date :sent_on, null: false
      t.integer :send_hour, null: false
      t.string :time_zone, null: false
      t.jsonb :items, null: false, default: []
      t.jsonb :goals_behind, null: false, default: []
      t.datetime :opened_at
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :daily_notifications, [ :user_id, :sent_on ], unique: true
    add_check_constraint :daily_notifications, "send_hour BETWEEN 0 AND 23", name: "chk_daily_notifications_send_hour"

    add_reference :push_deliveries, :daily_notification, type: :uuid,
      foreign_key: { on_delete: :cascade }, index: false
    add_index :push_deliveries, [ :subscription_type, :subscription_id, :daily_notification_id ],
      unique: true, where: "daily_notification_id IS NOT NULL",
      name: "index_push_deliveries_on_channel_daily_notification"
    add_index :push_deliveries, :daily_notification_id
  end
end
