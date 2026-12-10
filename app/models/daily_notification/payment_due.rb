# The morning before bills are due: which ones, and the account short for
# one, as the bill-not-covered insight finds it.
class DailyNotification::PaymentDue < DailyNotification::Row
  def self.morning? = true

  def self.describe(item)
    names = item["bills"].map { |bill| bill["name"] }
    short = item["bills"].select { |bill| bill["short_account"] }.map do |bill|
      I18n.t("daily_notifications.payment_short", account: bill["short_account"], name: bill["name"])
    end
    [ I18n.t("daily_notifications.payment_due", names: names.to_sentence), *short ].join(". ")
  end

  def items
    return [] if family.recurring_transactions_disabled?

    occurrences = due_tomorrow
    return [] if occurrences.empty?

    short = short_accounts(occurrences.map(&:id))
    bills = occurrences.map do |occurrence|
      { "name" => occurrence.recurring_transaction.display_name, "short_account" => short[occurrence.id] }
    end
    [ { "kind" => self.class.kind, "bills" => bills, "path" => bills_path } ]
  end

  private
    def due_tomorrow
      family.recurring_occurrences.open_status
        .where(recurring_transaction_id: family.recurring_transactions.payable.accessible_by(user).select(:id))
        .where("#{RecurringOccurrence::EFFECTIVE_DUE_ON_SQL} = ?", today + 1)
        .includes(recurring_transaction: :merchant)
        .sort_by { |occurrence| occurrence.recurring_transaction.display_name.to_s }
    end

    def short_accounts(occurrence_ids)
      Insight::Generators::BillNotCoveredGenerator.new(family).generate
        .select { |insight| occurrence_ids.include?(insight.metadata[:recurring_occurrence_id]) }
        .to_h { |insight| [ insight.metadata[:recurring_occurrence_id], insight.facts[:account] ] }
    end
end
