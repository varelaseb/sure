# One row of the set table (docs/specs/spending-notifications.spec.html#set-table).
# #items returns one item for each notification whose trigger has fired now,
# or none; items are stored as JSON, so keys are strings. A morning row is a
# day trigger: asked only at DailyNotification::MORNING_HOUR, once a day.
# .describe turns a stored item into Sure's plain lock-screen line. An advice
# row (#writer-advice) is worded by the assistant from .facts, what its line
# may say, never an amount.
class DailyNotification::Row
  include Rails.application.routes.url_helpers

  def self.kind
    name.demodulize.underscore
  end

  def self.describe(item)
    raise NotImplementedError
  end

  def self.advice? = false

  def self.morning? = false

  def self.facts(_item) = {}

  # The assistant's words when it gave them, else Sure's plain words.
  def self.line(item)
    item["words"].presence || describe(item)
  end

  def initialize(user:, today:)
    @user = user
    @today = today
  end

  def items
    raise NotImplementedError
  end

  private
    attr_reader :user, :today

    def family
      user.family
    end

    # This row's notifications sent so far.
    def sent
      user.daily_notifications.where(kind: self.class.kind)
    end

    # The budget the user's Budget page opens on, read without creating one.
    def current_budget
      return @current_budget if defined?(@current_budget)

      budget = Budget.find_existing(family, start_date: today, user: user)
      @current_budget = budget&.initialized? ? budget : nil
    end

    def budget_lines(budget)
      budget.budget_categories.reject(&:subcategory?).select(&:budgeted?)
    end

    # The ids this row's notifications named from date on.
    def ids_told_since(date)
      sent.where(sent_on: date..).pluck(:item).flat_map { |item| item["ids"] || [] }
    end

    # For a row told once until what it named clears: settles each told
    # notification none of whose ids still hold, and returns the ids the
    # rest still tell.
    def ids_still_told(told, holding_ids)
      standing = told.unsettled.to_a.select do |notification|
        next true if notification.item["ids"].intersect?(holding_ids)

        notification.settle!
        false
      end
      standing.flat_map { |notification| notification.item["ids"] }
    end
end
