# How a pace reads (docs/specs/spending-pace.spec.html#verdict-table): its
# verdict's word, icon and color, the line under it, and its amounts. Shared
# by the pace card and the pace screen's category rows; the includer gives
# `pace`, `currency` and `end_date`.
module UI::PaceCard::Wording
  VERDICT_COLORS = {
    "on_pace" => "success",
    "ease_off" => "warning",
    "slow_down" => "destructive",
    "over_budget" => "destructive"
  }.freeze

  VERDICT_ICONS = {
    "on_pace" => "circle-check",
    "ease_off" => "gauge",
    "slow_down" => "gauge",
    "over_budget" => "triangle-alert"
  }.freeze

  FILL_CLASSES = {
    "success" => "bg-success",
    "warning" => "bg-warning",
    "destructive" => "bg-destructive"
  }.freeze

  TEXT_CLASSES = {
    "success" => "text-success",
    "warning" => "text-warning",
    "destructive" => "text-destructive"
  }.freeze

  def verdict
    pace.verdict
  end

  def verdict_word
    t("UI.pace_card.verdicts.#{verdict}")
  end

  def verdict_icon
    VERDICT_ICONS.fetch(verdict)
  end

  def verdict_color
    VERDICT_COLORS.fetch(verdict)
  end

  def fill_class
    FILL_CLASSES.fetch(verdict_color)
  end

  def verdict_text_class
    TEXT_CLASSES.fetch(verdict_color)
  end

  # The line under the verdict, its lead in bold: on pace, only the amount
  # left this week.
  def line
    case verdict
    when "on_pace"
      carried = pace.carried_from_last_week
      safe_join([
        t("UI.pace_card.on_pace.left_html", amount: strong(money(pace.left_this_week))),
        (t("UI.pace_card.on_pace.carried", amount: money(carried)) if carried.positive?),
        t("UI.pace_card.on_pace.per_week", amount: money(pace.left_per_week), end_date: end_date_label)
      ].compact, " · ")
    when "ease_off"
      safe_join([ strong(behind_text), per_week_left ], " · ")
    when "slow_down"
      safe_join([ strong(weeks_behind_text), per_week_left ], " · ")
    when "over_budget"
      safe_join([ strong(behind_text), t("UI.pace_card.over_budget.until", end_date: end_date_label) ], " ")
    end
  end

  # How much behind, or how much over once Over budget.
  def behind_text
    if verdict == "over_budget"
      t("UI.pace_card.over_budget.over", amount: money(pace.over_by))
    else
      t("UI.pace_card.ease_off.behind", amount: money(pace.behind))
    end
  end

  def weeks_behind_text
    t("UI.pace_card.slow_down.behind", count: pace.weeks_behind)
  end

  def per_week_left
    t("UI.pace_card.per_week_left", amount: money(pace.left_per_week))
  end

  def money(amount)
    Money.new(amount, currency).format(precision: 0)
  end

  def end_date_label
    I18n.l(end_date, format: "%b %-d")
  end

  private
    def strong(text)
      tag.strong(text, class: "font-medium text-primary")
    end
end
