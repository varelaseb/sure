# The month's pace moving off On pace (docs/specs/spending-pace.spec.html#verdict-table),
# or from one off verdict to a worse one. Back on pace settles what was told,
# so the next move off is told again. The item keeps how far behind or over
# for the assistant's reading of the record; the lock screen names only the
# verdict and, for Slow down, the weeks behind.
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

  def items
    budget = current_budget
    pace = budget&.pace
    return [] unless pace

    standing = sent.unsettled.where(sent_on: budget.start_date..).to_a
    unless VERDICTS.include?(pace.verdict)
      standing.each(&:settle!)
      return []
    end
    return [] if standing.any? { |told| VERDICTS.index(told.item["verdict"]).to_i >= VERDICTS.index(pace.verdict) }

    [ { "kind" => self.class.kind, "verdict" => pace.verdict, "weeks_behind" => pace.weeks_behind,
      "behind" => pace.behind.to_d.to_s, "over_by" => pace.over_by.to_d.to_s, "currency" => budget.currency,
      "path" => root_path } ]
  end
end
