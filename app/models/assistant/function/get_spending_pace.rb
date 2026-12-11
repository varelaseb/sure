class Assistant::Function::GetSpendingPace < Assistant::Function
  include Assistant::Function::MonthResolvable

  self.changes_data = false

  MAX_PRIOR_MONTHS = 11

  class << self
    def name
      "get_spending_pace"
    end

    def description
      <<~INSTRUCTIONS
        Use this to see how the user's spending pace has gone: each time the month's pace
        verdict changed, and each time a budget category's did, with the week it changed in
        and how far behind it was then.

        Pace reads spending outside bills week by week (Monday to Sunday) against the
        budget after bills. A week's overspend is taken from the next week, so the user
        stays behind until spending catches up; a week's underspend is set aside, never
        added to later weeks. Verdicts: `on_pace`, `ease_off` (behind by up to half a
        week's share), `slow_down` (behind by more), `over_budget` (spending outside bills
        reached the budget after bills).

        Great for questions like:
        - How has my pace gone this month?
        - When did I fall behind, and by how much?
        - Which categories keep falling behind, so the budget can be rebuilt to fit?

        Parameters:
        - `month` (optional): "YYYY-MM" or "MMM-YYYY". Defaults to the current month.
        - `prior_months` (optional): integer 0..#{MAX_PRIOR_MONTHS}, months before it to include.

        Example:

        ```
        get_spending_pace({ prior_months: 2 })
        ```
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      properties: {
        month: {
          type: "string",
          description: "Target month in YYYY-MM or MMM-YYYY format. Defaults to the current month."
        },
        prior_months: {
          type: "integer",
          description: "Number of months before the target month to also return.",
          minimum: 0,
          maximum: MAX_PRIOR_MONTHS
        }
      }
    )
  end

  def progress_label(params = {})
    month = progress_month_label(progress_param(params, "month"))
    month ? progress_t(:progress_named, month:) : progress_t
  end

  def call(params = {})
    target_start = resolve_month_start(params["month"])
    prior = params["prior_months"].to_i.clamp(0, MAX_PRIOR_MONTHS)

    months = (0..prior).to_a.reverse.filter_map do |offset|
      budget = Budget.find_existing(family, start_date: target_start << offset, user: user)
      serialize_month(budget) if budget
    end

    { currency: family.currency, months: months }
  end

  private
    def serialize_month(budget)
      records = budget.pace_verdicts.includes(:category).order(:created_at)

      payload = {
        month: budget.to_param,
        period: { start_date: budget.start_date, end_date: budget.end_date },
        verdict_changes: records.map { |record| serialize_record(record) }
      }

      if budget.current? && (pace = budget.pace)
        payload[:now] = {
          verdict: pace.verdict,
          left_this_week: format_money(pace.left_this_week),
          left_per_week: format_money(pace.left_per_week),
          weeks_behind: pace.weeks_behind
        }
      end

      payload
    end

    def serialize_record(record)
      {
        recorded_at: record.created_at.iso8601,
        week_starting: record.week_start_date,
        scope: record.category ? record.category.name : "month",
        verdict: record.verdict,
        behind: format_money(record.behind),
        weeks_behind: record.weeks_behind
      }
    end

    def format_money(value)
      Money.new(value || 0, family.currency).format
    end
end
