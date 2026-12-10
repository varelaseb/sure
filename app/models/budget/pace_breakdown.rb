# Which of a budget's categories are behind their own pace, for the pace
# screen (docs/specs/spending-pace.spec.html#behind): the lines behind, most
# money behind first, the lines on pace, and the spending no budget judges.
class Budget::PaceBreakdown
  # `subcategories` are those sharing the line's budget that spent this week,
  # each with what it spent, the most first.
  Line = Data.define(:budget_category, :pace, :subcategories) do
    delegate :name, to: :budget_category

    # Behind, or how much over once Over budget: what the list sorts by.
    def money_behind
      pace.verdict == "over_budget" ? pace.over_by : pace.behind
    end
  end

  Spending = Data.define(:budget_category, :spent) do
    delegate :name, to: :budget_category
  end

  attr_reader :budget

  def initialize(budget)
    @budget = budget
  end

  def behind
    @behind ||= lines.reject { |line| line.pace.verdict == "on_pace" }
                     .sort_by { |line| [ -line.money_behind, line.name ] }
                     .map { |line| line.with(subcategories: subcategories_spent_this_week(line)) }
  end

  def on_pace
    @on_pace ||= lines.select { |line| line.pace.verdict == "on_pace" }.sort_by(&:name)
  end

  def left_this_week_on_pace
    on_pace.sum { |line| line.pace.left_this_week }
  end

  # Spending outside bills in categories with no budget of their own, and
  # uncategorized, the most first.
  def no_budget
    @no_budget ||= (unbudgeted_lines + [ budget.uncategorized_budget_category ])
      .map { |bc| Spending.new(budget_category: bc, spent: unbudgeted_spent(bc)) }
      .select { |spending| spending.spent.positive? }
      .sort_by { |spending| [ -spending.spent, spending.name ] }
  end

  def no_budget_spent
    no_budget.sum(&:spent)
  end

  private
    # A line whose bills take its whole budget has nothing to pace unless it
    # spent outside them.
    def lines
      @lines ||= budget.category_paces
        .reject { |_bc, pace| pace.flexible_budget <= 0 && pace.spent <= 0 }
        .map { |bc, pace| Line.new(budget_category: bc, pace: pace, subcategories: []) }
    end

    def subcategories_spent_this_week(line)
      week_start = line.pace.this_week.start_date
      line.budget_category.subcategories.select(&:inherits_parent_budget?)
        .map { |sub| Spending.new(budget_category: sub, spent: spent_between(sub, week_start, line.pace.today)) }
        .select { |spending| spending.spent.positive? }
        .sort_by { |spending| [ -spending.spent, spending.name ] }
    end

    # Parent lines with no budget; a subcategory with none shares its
    # parent's, and its spending is in the parent's.
    def unbudgeted_lines
      budget.budget_categories.reject(&:subcategory?).select { |bc| bc[:budgeted_spending].to_d <= 0 }
    end

    # A no-budget parent's spending, less what its own-budget subcategories
    # spent, which their own pace counts.
    def unbudgeted_spent(bc)
      paced_subcategories = bc.subcategories.reject(&:inherits_parent_budget?)
      spent_between(bc, budget.start_date, today) - paced_subcategories.sum { |sub| spent_between(sub, budget.start_date, today) }
    end

    def spent_between(bc, from, to)
      budget.spending_outside_bills_through(to, budget_category: bc) -
        budget.spending_outside_bills_through(from - 1, budget_category: bc)
    end

    def today
      Date.current.clamp(budget.start_date, budget.end_date)
    end
end
