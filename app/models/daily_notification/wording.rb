# The assistant words the day's advice rows from the user's memory
# (docs/specs/spending-notifications.spec.html#writer). Sure has already
# decided what each row tells and every number in it; a line that drops one
# of those numbers or names, adds another number, or names a currency keeps
# Sure's plain words. The notification goes once the lines are in, or when
# the assistant fails or WORDING_WAIT runs out, whichever comes first.
class DailyNotification::Wording
  include Ai::Requester
  ai_feature :notification_advice

  MAX_LENGTH = 160
  MAX_CHAT_MESSAGES = 10
  MAX_MESSAGE_LENGTH = 300
  # A currency sign, or the family's currency code, would carry an amount
  # onto the lock screen.
  MONEY = /\p{Sc}/

  # Starts the wording and the deadline; false when there is nothing to
  # word or the assistant is not available, so the caller delivers now.
  def self.start(notification)
    return false if notification.advice_items.empty?
    return false unless Ai.available?(ai_feature, family: notification.user.family, user: notification.user)

    Ai::GenerationRun.enqueue(ai_feature, family: notification.user.family, ids: [ notification.id ], id: notification.id)
    DeliverDailyNotificationJob.set(wait: DailyNotification::WORDING_WAIT).perform_later(notification)
    true
  rescue StandardError => error
    Rails.error.report(error, handled: true, context: { feature: ai_feature.to_s })
    false
  end

  def self.from_ai_job(window:, family_id:, id:, **)
    window.take_matching { |ids| ids }
    new(DailyNotification.joins(:user).find_by!(id: id, users: { family_id: family_id }))
  end

  attr_reader :notification

  def initialize(notification)
    @notification = notification
  end

  def ai_generation
    return if notification.delivered?

    # The user may have turned AI off since the send hour.
    availability = Ai.availability(self.class.ai_feature, family: user.family, user: user)
    raise Ai::Error::Unavailable.new(availability.reason) unless availability.available?

    Ai::Generations::WordNotification.new(
      rows: rows, strategy: memory.strategy, other: memory.other, goals: goal_names, bills: bill_names,
      chat_messages: chat_messages, family: user.family, user: user
    )
  end

  # Under the notification's lock, so words that come after it went are
  # dropped rather than written over what the phone showed.
  def apply_ai(result)
    words = result.value[:lines].to_h { |line| [ line[:kind].to_s, line[:text].to_s.squish ] }
    notification.with_lock do
      next 0 if notification.delivered?

      worded = 0
      items = notification.items.map do |item|
        text = words[item["kind"]]
        next item unless text && advice_kinds.include?(item["kind"]) && keeps_sures_facts?(text, item)

        worded += 1
        item.merge("words" => text)
      end
      notification.update!(items: items)
      worded
    end
  end

  def ai_finished(_count) = notification.deliver!

  def ai_failed(error)
    DebugLogEntry.capture(
      category: "daily_notification", level: "warn", message: "The assistant could not word the daily notification",
      source: self.class.name, family: user.family, user: user,
      metadata: { error_class: error.class.name, error_message: error.message.to_s.truncate(500), daily_notification_id: notification.id }
    )
    notification.deliver!
  end

  def ai_correlation_id = "daily_notification:#{notification.id}"

  private
    def user = notification.user

    def memory
      @memory ||= Assistant::Memory.new(user)
    end

    def advice_kinds
      notification.advice_items.map { |item| item["kind"] }
    end

    def rows
      notification.advice_items.map do |item|
        row = row_for(item)
        { kind: item["kind"], plain_words: row.describe(item), facts: row.facts(item) }
      end
    end

    def row_for(item)
      DailyNotification::ROWS.find { |row| row.kind == item["kind"] }
    end

    # Every number and name Sure gave stays in, and no other number or any
    # currency comes with them.
    def keeps_sures_facts?(text, item)
      return false if text.length > MAX_LENGTH || text.match?(MONEY) || currency_codes.any? { |code| text.match?(/\b#{code}\b/i) }

      values = row_for(item).facts(item).values.flatten.compact
      numbers = values.select { |value| value.is_a?(Numeric) }.map(&:to_s)
      names = values.select { |value| value.is_a?(String) }
      return false unless names.all? { |name| text.downcase.include?(name.downcase) }

      rest = names.reduce(text) { |left, name| left.gsub(/#{Regexp.escape(name)}/i, " ") }
      said = rest.scan(/\d+(?:[.,]\d+)*/)
      numbers.all? { |number| said.include?(number) } && (said - numbers).empty?
    end

    def currency_codes
      @currency_codes ||= ([ user.family.currency ] + notification.items.filter_map { |item| item["currency"] }).uniq.map { |code| Regexp.escape(code) }
    end

    # Goals' order, as Goals shows it.
    def goal_names
      Goal.active_prepared_for(user.family).map(&:name)
    end

    # His plan of bills, by name and next due date.
    def bill_names
      return [] if user.family.recurring_transactions_disabled?

      user.family.recurring_transactions.payable.accessible_by(user)
        .order(:next_expected_date).limit(20)
        .map { |bill| { name: bill.display_name, next_due: bill.next_expected_date&.iso8601 } }
    end

    def chat_messages
      UserMessage.joins(:chat).where(chats: { user_id: user.id })
        .order(created_at: :desc).limit(MAX_CHAT_MESSAGES)
        .map { |message| message.content.to_s.squish.truncate(MAX_MESSAGE_LENGTH) }
        .reverse
    end
end
