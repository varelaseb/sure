# A goal that turns Behind: told once, and again only after it has been
# back on track, which settles the notification that told it.
class DailyNotification::BehindOnSavings < DailyNotification::Row
  def self.describe(item)
    I18n.t("daily_notifications.behind_on_savings", names: item["names"].to_sentence)
  end

  def items
    behind = family.goals.where(state: "active").alphabetically.select(&:behind_pace?)
    told = ids_still_told(sent, behind.map(&:id))
    behind.reject { |goal| told.include?(goal.id) }.map do |goal|
      { "kind" => self.class.kind, "ids" => [ goal.id ], "names" => [ goal.name ], "path" => goal_path(goal) }
    end
  end
end
