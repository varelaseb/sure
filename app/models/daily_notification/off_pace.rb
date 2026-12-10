# The month's pace moving to an off verdict (docs/specs/spending-pace.spec.html#verdict-table)
# from On pace or from a better off verdict, each move compared with the
# verdict just before it, as the pace record keeps them
# (docs/specs/spending-pace.spec.html#pace-record). The item keeps how far behind or over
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

    move = PaceVerdict.record!(budget: budget, pace: pace)
    return [] unless VERDICTS.include?(move.verdict)
    return [] if sent.exists?(created_at: move.created_at..)

    before = budget.pace_verdicts.for_month.where(created_at: ...move.created_at).order(:created_at).last
    return [] if before && rank(before.verdict) >= rank(move.verdict)

    [ { "kind" => self.class.kind, "verdict" => pace.verdict, "weeks_behind" => pace.weeks_behind,
      "behind" => pace.behind.to_d.to_s, "over_by" => pace.over_by.to_d.to_s, "currency" => budget.currency,
      "path" => root_path } ]
  end

  private
    # On pace below every off verdict.
    def rank(verdict)
      VERDICTS.index(verdict) || -1
    end
end
