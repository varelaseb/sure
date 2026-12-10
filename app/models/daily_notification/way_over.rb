# A budget category whose spending this month reaches one and a half times
# its budget, told once a month for each category.
class DailyNotification::WayOver < DailyNotification::Row
  RATIO = 1.5

  def self.describe(item)
    I18n.t("daily_notifications.way_over", names: item["names"].to_sentence)
  end

  def items
    budget = current_budget
    return [] unless budget

    told = ids_told_since(budget.start_date)
    budget_lines(budget).select { |line| way_over?(line) && told.exclude?(line.category.id) }.map do |line|
      { "kind" => self.class.kind, "ids" => [ line.category.id ], "names" => [ line.name ], "path" => budget_path(budget) }
    end
  end

  private
    def way_over?(line)
      budget = line.display_budgeted_spending.to_d + line.display_rolled_over_amount.to_d
      line.actual_spending.to_d >= budget * RATIO
    end
end
