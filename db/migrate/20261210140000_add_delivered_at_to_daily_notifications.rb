# When the day's notification went to the phones: right away, or once the
# assistant worded its advice rows or ran out of time. Every earlier row went
# out as it was written.
class AddDeliveredAtToDailyNotifications < ActiveRecord::Migration[8.1]
  def up
    add_column :daily_notifications, :delivered_at, :datetime
    execute "UPDATE daily_notifications SET delivered_at = created_at"
  end

  def down
    remove_column :daily_notifications, :delivered_at
  end
end
