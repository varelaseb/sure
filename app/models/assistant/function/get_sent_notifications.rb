# The records of the daily notifications Sure sent the user
# (docs/specs/spending-notifications.spec.html#set-record), amounts included,
# so the assistant can say what Sure warned about and help rebuild budgets.
class Assistant::Function::GetSentNotifications < Assistant::Function
  self.changes_data = false

  DEFAULT_WEEKS = 4
  MAX_WEEKS = 26

  class << self
    def name
      "get_sent_notifications"
    end

    def description
      <<~INSTRUCTIONS
        Use this to see what Sure's daily phone notification told the user: each one sent,
        with the day, the week (starting Monday), and each thing it told by kind, with the
        categories, goal, or bills it named, and how much and how many weeks behind.

        Kinds: `way_over` (a category reached 1.5x its budget), `payment_due` (bills due the
        next day), `off_pace` (the month's pace verdict), `categories_off_pace` (categories
        behind their own pace), `behind_on_savings`, `extra_money` (last month's surplus to put
        toward the first goal), `weekly_recap`, `statements_to_upload` (last month's
        statements ready to upload, by account).

        Great for questions like:
        - What did Sure warn me about last week?
        - Which categories keep falling behind?

        Parameters:
        - `weeks` (optional): integer 1..#{MAX_WEEKS}, how many weeks back to read. Defaults to #{DEFAULT_WEEKS}.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      properties: {
        weeks: { type: "integer", description: "How many weeks back to read.", minimum: 1, maximum: MAX_WEEKS }
      }
    )
  end

  def call(params = {})
    weeks = (params["weeks"] || DEFAULT_WEEKS).to_i.clamp(1, MAX_WEEKS)
    since = Date.current.beginning_of_week(:monday) - (weeks - 1).weeks

    notifications = user.daily_notifications.told.where(sent_on: since..).order(:sent_on)
    { notifications: notifications.map { |notification| serialize(notification) } }
  end

  private
    def serialize(notification)
      {
        sent_on: notification.sent_on,
        week_starting: notification.sent_on.beginning_of_week(:monday),
        opened: notification.opened_at.present?,
        told: notification.items.map { |item| serialize_item(item) }
      }
    end

    def serialize_item(item)
      told = { kind: item["kind"], words: DailyNotification::ROWS.find { |row| row.kind == item["kind"] }&.line(item) }
      currency = item["currency"] || family.currency
      money = ->(value) { Money.new(value.to_d, currency).format if value }

      case item["kind"]
      when "off_pace"
        told.merge(verdict: item["verdict"], behind: money.(item["behind"]), weeks_behind: item["weeks_behind"], over_by: money.(item["over_by"]))
      when "categories_off_pace"
        told.merge(categories: item["categories"].map do |category|
          { name: category["name"], verdict: category["verdict"], behind: money.(category["behind"]), weeks_behind: category["weeks_behind"] }
        end)
      when "extra_money"
        told.merge(goal: item["goal_name"], amount: money.(item["amount"]))
      when "weekly_recap"
        told.merge(over: item["over"], under: item["under"], categories_over: item["names"])
      when "payment_due"
        told.merge(bills: item["bills"])
      else
        told.merge(item.slice("names").symbolize_keys)
      end
    end
end
