# Each notification now goes on its own trigger
# (docs/specs/spending-notifications.spec.html#set-when): one record per
# notification, with no send hour, no press count, and no daily snapshot.
# A day's digest already kept becomes one record per thing it told.
class MakeDailyNotificationsOnePerTrigger < ActiveRecord::Migration[8.1]
  def up
    remove_index :daily_notifications, [ :user_id, :sent_on ]
    remove_check_constraint :daily_notifications, name: "chk_daily_notifications_send_hour"
    add_column :daily_notifications, :kind, :string
    add_column :daily_notifications, :item, :jsonb
    add_column :daily_notifications, :settled_at, :datetime

    execute <<~SQL
      DELETE FROM daily_notifications WHERE jsonb_array_length(items) = 0;
      UPDATE daily_notifications SET kind = items->0->>'kind', item = items->0;
      INSERT INTO daily_notifications (user_id, sent_on, send_hour, time_zone, items, kind, item, delivered_at, created_at, updated_at)
        SELECT user_id, sent_on, send_hour, time_zone, '[]'::jsonb, told.value->>'kind', told.value, delivered_at, created_at, updated_at
        FROM daily_notifications, jsonb_array_elements(items) WITH ORDINALITY AS told(value, position)
        WHERE told.position > 1;
      UPDATE daily_notifications SET kind = 'category_off_pace', item = jsonb_set(item, '{kind}', '"category_off_pace"')
        WHERE kind = 'categories_off_pace';
    SQL

    remove_column :daily_notifications, :items
    remove_column :daily_notifications, :goals_behind
    remove_column :daily_notifications, :send_hour
    remove_column :daily_notifications, :opened_at
    change_column_null :daily_notifications, :kind, false
    change_column_null :daily_notifications, :item, false
    add_index :daily_notifications, [ :user_id, :kind, :created_at ]
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
