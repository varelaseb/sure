# Whether spending outside bills is on pace with a budget, week by week
# (docs/specs/spending-pace.spec.html#pace). Weeks run Monday through Sunday,
# cut at the period's start and end. A week's overspend is carried into the
# next week's allowance; an underspend is never carried, and is set aside as
# surplus once its week ends.
class Budget::Pace
  VERDICTS = %w[on_pace ease_off slow_down over_budget].freeze

  Week = Data.define(:start_date, :end_date, :allowance, :carried, :spent) do
    def left = allowance - spent
  end

  attr_reader :flexible_budget, :start_date, :end_date, :today

  # `spent_through` returns spending outside bills from the period's start
  # through a date, in the budget's currency.
  def initialize(flexible_budget:, start_date:, end_date:, spent_through:, today: Date.current)
    @flexible_budget = flexible_budget.to_d
    @start_date = start_date
    @end_date = end_date
    @spent_through = spent_through
    @today = today.clamp(start_date, end_date)
    @ended = today > end_date
  end

  def week_share
    flexible_budget * 7 / period_days
  end

  def spent
    weeks.sum(&:spent)
  end

  def this_week
    weeks.last
  end

  def left_this_week
    this_week.left
  end

  def carried_from_last_week
    this_week.carried
  end

  def behind
    [ -left_this_week, 0 ].max
  end

  def weeks_behind
    return 0 unless behind.positive? && week_share.positive?

    (behind / week_share).ceil
  end

  def over_by
    [ spent - flexible_budget, 0 ].max
  end

  # Each ended week's underspend, which no later week can spend.
  def surplus
    ended_weeks.sum { |week| [ week.left, 0 ].max }
  end

  def left_per_week
    weeks_left = [ (end_date - today + 1) / 7r, 1 ].max
    [ (flexible_budget - spent - surplus) / weeks_left, 0 ].max
  end

  # Where the bar's mark falls: what should have been spent by this week's end.
  def should_have_spent
    spent + left_this_week
  end

  # Over budget once spending passes the flexible budget, or reaches one above
  # zero: a line its bills fill reads on pace until something else is spent
  # (docs/specs/spending-pace.spec.html#verdict-used-up).
  def verdict
    if spent > flexible_budget || (spent == flexible_budget && flexible_budget.positive?) then "over_budget"
    elsif left_this_week >= 0 then "on_pace"
    elsif behind <= week_share / 2 then "ease_off"
    else "slow_down"
    end
  end

  def weeks
    @weeks ||= begin
      carried = 0
      spent_before = 0
      week_ranges.map do |from, to|
        spent_by_end = @spent_through.call([ to, today ].min).to_d
        share = flexible_budget * ((to - from).to_i + 1) / period_days
        week = Week.new(start_date: from, end_date: to, allowance: share - carried, carried: carried, spent: spent_by_end - spent_before)
        carried = [ -week.left, 0 ].max
        spent_before = spent_by_end
        week
      end
    end
  end

  private
    def period_days
      (end_date - start_date).to_i + 1
    end

    # The weeks from the period's start through today's.
    def week_ranges
      ranges = []
      from = start_date
      while from <= today
        to = [ from.end_of_week(:monday), end_date ].min
        ranges << [ from, to ]
        from = to + 1
      end
      ranges
    end

    def ended_weeks
      @ended ? weeks : weeks[0...-1]
    end
end
