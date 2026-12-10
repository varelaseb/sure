# The month's pace off On pace (docs/specs/spending-pace.spec.html#verdict-table),
# told at most once a week. The item keeps how far behind or over for the
# assistant's reading of the record; the lock screen names only the verdict
# and, for Slow down, the weeks behind.
class DailyNotification::OffPace < DailyNotification::Row
  VERDICTS = %w[ease_off slow_down over_budget].freeze

  def self.advice? = true

  def self.describe(item)
    verdict = I18n.t("daily_notifications.off_pace.verdicts.#{item["verdict"]}")
    if item["verdict"] == "slow_down"
      I18n.t("daily_notifications.off_pace.slow_down", verdict: verdict, count: item["weeks_behind"])
    else
      I18n.t("daily_notifications.off_pace.line", verdict: verdict)
    end
  end

  def self.facts(item)
    { "verdict" => I18n.t("daily_notifications.off_pace.verdicts.#{item["verdict"]}"),
      "weeks_behind" => (item["weeks_behind"] if item["verdict"] == "slow_down") }.compact
  end

  def item
    budget = current_budget
    pace = budget&.pace
    return unless pace && VERDICTS.include?(pace.verdict)
    return if items_told_since(today.beginning_of_week(:monday)).any?

    { "kind" => self.class.kind, "verdict" => pace.verdict, "weeks_behind" => pace.weeks_behind,
      "behind" => pace.behind.to_d.to_s, "over_by" => pace.over_by.to_d.to_s, "currency" => budget.currency,
      "path" => root_path }
  end
end
