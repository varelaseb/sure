# A budget category falling behind its own pace, whatever the month's pace.
# Catching up settles what was told, so it is told again only once it falls
# behind again. The item keeps how far behind it was for the assistant's
# reading of the record; the lock screen names only the category.
class DailyNotification::CategoryOffPace < DailyNotification::Row
  def self.advice? = true

  def self.describe(item)
    I18n.t("daily_notifications.category_off_pace", names: item["names"].to_sentence)
  end

  def self.facts(item)
    { "categories" => item["names"] }
  end

  def items
    budget = current_budget
    return [] unless budget

    behind = budget.category_paces.reject { |_line, pace| pace.verdict == "on_pace" }
    told = ids_still_told(sent.where(sent_on: budget.start_date..), behind.map { |line, _pace| line.category.id })
    behind.reject { |line, _pace| told.include?(line.category.id) }
      .sort_by { |line, _pace| line.name.to_s.downcase }
      .map { |line, pace| item_for(budget, line, pace) }
  end

  private
    def item_for(budget, line, pace)
      category = { "id" => line.category.id, "name" => line.name, "verdict" => pace.verdict,
        "behind" => pace.behind.to_d.to_s, "weeks_behind" => pace.weeks_behind }
      { "kind" => self.class.kind, "ids" => [ category["id"] ], "names" => [ category["name"] ],
        "categories" => [ category ], "currency" => budget.currency, "path" => budget_path(budget) }
    end
end
