# A goal that turned Behind since the last send hour: told once, and again
# only after it has been back on track.
class DailyNotification::BehindOnSavings < DailyNotification::Row
  def self.describe(item)
    I18n.t("daily_notifications.behind_on_savings", names: item["names"].to_sentence)
  end

  def item
    before = earlier.order(sent_on: :desc).pick(:goals_behind) || []
    turned = goals_behind.reject { |goal| before.include?(goal.id) }
    return if turned.empty?

    { "kind" => self.class.kind, "ids" => turned.map(&:id), "names" => turned.map(&:name),
      "path" => goal_path(turned.first) }
  end

  def remembered
    { goals_behind: goals_behind.map(&:id) }
  end

  private
    def goals_behind
      @goals_behind ||= family.goals.where(state: "active").alphabetically.select(&:behind_pace?)
    end
end
