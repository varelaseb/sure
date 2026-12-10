# Monday morning's count of the month's budget categories over and under,
# naming the ones over.
class DailyNotification::WeeklyRecap < DailyNotification::Row
  def self.advice? = true

  def self.morning? = true

  def self.facts(item)
    { "over" => item["over"], "under" => item["under"], "categories_over" => item["names"] }
  end

  def self.describe(item)
    if item["names"].any?
      I18n.t("daily_notifications.weekly_recap.over", over: item["over"], under: item["under"], names: item["names"].to_sentence)
    else
      I18n.t("daily_notifications.weekly_recap.none_over", over: item["over"], under: item["under"])
    end
  end

  def items
    return [] unless today.monday?

    budget = current_budget
    return [] unless budget

    lines = budget_lines(budget)
    return [] if lines.empty?

    over = lines.select(&:over_budget?)
    [ { "kind" => self.class.kind, "over" => over.size, "under" => lines.size - over.size,
      "names" => over.map(&:name), "path" => budget_path(budget) } ]
  end
end
