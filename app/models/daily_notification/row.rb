# One row of the daily notification's set. #item returns what the row tells
# today, or nil; items are stored as JSON, so keys are strings. .describe
# turns a stored item into Sure's plain lock-screen line. An advice row
# (docs/specs/spending-notifications.spec.html#writer-advice) is worded by the
# assistant from .facts, what its line may say, never an amount.
class DailyNotification::Row
  include Rails.application.routes.url_helpers

  def self.kind
    name.demodulize.underscore
  end

  def self.describe(item)
    raise NotImplementedError
  end

  def self.advice? = false

  def self.facts(_item) = {}

  # The assistant's words when it gave them, else Sure's plain words.
  def self.line(item)
    item["words"].presence || describe(item)
  end

  def initialize(user:, today:, earlier:)
    @user = user
    @today = today
    @earlier = earlier
  end

  def item
    raise NotImplementedError
  end

  # Attributes the row keeps on today's notification for tomorrow's check.
  def remembered
    {}
  end

  private
    attr_reader :user, :today, :earlier

    def family
      user.family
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

    def items_told_since(date)
      earlier.where(sent_on: date...).flat_map { |notification| notification.items.select { |item| item["kind"] == self.class.kind } }
    end
end
