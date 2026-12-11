# Every category of a budget, for the pace screen
# (docs/specs/spending-pace.spec.html#behind-list): each line with a budget
# and each other that spent this month, the most spent first, each
# subcategory under its parent, the most spent first.
class Budget::PaceBreakdown
  # `spent` is the line's spending this month as the budget page shows it,
  # bills included; its pace is nil with no pace of its own (#behind-no-pace).
  Row = Data.define(:budget_category, :spent, :subcategories) do
    delegate :category, :pace, to: :budget_category
  end

  attr_reader :budget

  def initialize(budget)
    @budget = budget
  end

  def rows
    @rows ||= ranked(budget.budget_categories.reject(&:subcategory?) + [ budget.uncategorized_budget_category ])
      .map { |row| row.with(subcategories: ranked(row.budget_category.subcategories)) }
  end

  private
    # A line has a pace exactly when it has a budget of its own.
    def ranked(budget_categories)
      budget_categories
        .map { |bc| Row.new(budget_category: bc, spent: bc.actual_spending, subcategories: []) }
        .select { |row| row.pace || row.spent.positive? }
        .sort_by { |row| [ -row.spent, row.category.display_name ] }
    end
end
