# Last month's statements ready to upload, told every day from the family's
# statement day until each is in, as AccountStatement::ToUpload finds them.
class DailyNotification::StatementsToUpload < DailyNotification::Row
  def self.describe(item)
    I18n.t("daily_notifications.statements_to_upload", names: item["accounts"].to_sentence)
  end

  def item
    rows = AccountStatement::ToUpload.new(family, accounts: user.accessible_accounts, as_of: today).rows
    return if rows.empty?

    { "kind" => self.class.kind, "accounts" => rows.map { |row| row.account.name },
      "month" => rows.first.month.iso8601, "path" => account_statements_path }
  end
end
