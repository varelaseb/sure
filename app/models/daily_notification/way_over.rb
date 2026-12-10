# A budget category whose spending this month reached one and a half times
# its budget, told once a month for each category.
class DailyNotification::WayOver < DailyNotification::Row
  RATIO = 1.5

  def self.describe(item)
    I18n.t("daily_notifications.way_over", names: item["names"].to_sentence)
  end

  def item
    budget = current_budget
    return unless budget

    told = items_told_since(budget.start_date).flat_map { |item| item["ids"] }
    over = budget_lines(budget).select { |line| way_over?(line) && told.exclude?(line.category.id) }
    return if over.empty?

    { "kind" => self.class.kind, "ids" => over.map { |line| line.category.id }, "names" => over.map(&:name),
      "path" => budget_path(budget) }
  end

  private
    def way_over?(line)
      budget = line.display_budgeted_spending.to_d + line.display_rolled_over_amount.to_d
      line.actual_spending.to_d >= budget * RATIO
    end
end
