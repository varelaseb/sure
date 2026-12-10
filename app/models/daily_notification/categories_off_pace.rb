# Budget categories behind their own pace, whatever the month's pace, told
# at most once a week. Each category keeps how far behind it was for the
# assistant's reading of the record; the lock screen names only the categories.
class DailyNotification::CategoriesOffPace < DailyNotification::Row
  def self.advice? = true

  def self.describe(item)
    I18n.t("daily_notifications.categories_off_pace", names: item["names"].to_sentence)
  end

  def self.facts(item)
    { "categories" => item["names"] }
  end

  def item
    budget = current_budget
    return unless budget
    return if items_told_since(today.beginning_of_week(:monday)).any?

    behind = budget.category_paces.reject { |_line, pace| pace.verdict == "on_pace" }
      .sort_by { |line, _pace| line.name.to_s.downcase }
    return if behind.empty?

    categories = behind.map do |line, pace|
      { "id" => line.category.id, "name" => line.name, "verdict" => pace.verdict,
        "behind" => pace.behind.to_d.to_s, "weeks_behind" => pace.weeks_behind }
    end
    { "kind" => self.class.kind, "ids" => categories.map { |category| category["id"] },
      "names" => categories.map { |category| category["name"] }, "categories" => categories,
      "currency" => budget.currency, "path" => budget_path(budget) }
  end
end
