# The pace screen the pace card opens (docs/specs/spending-pace.spec.html#behind):
# the month's verdict, then which categories are behind their own pace.
class PacesController < ApplicationController
  include BudgetOwnership

  before_action :set_budget

  def show
    @breakdown = Budget::PaceBreakdown.new(@budget)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end

  # The pace screen's second direction, the budget page with the categories
  # behind pace leading, for the round's review only.
  def budget_first
    @breakdown = Budget::PaceBreakdown.new(@budget)
    @editable = @budget.editable_by?(Current.user)
    @switch_options = budget_switch_options(@budget)
    @breadcrumbs = plan_breadcrumb_prefix + [ [ t("breadcrumbs.budgets"), nil ] ]
    render "budgets/show"
  end

  private
    # The budget Home's pace card reads; with none to pace, the card already
    # asks for one on Budgets.
    def set_budget
      @budget = Budget.find_existing(Current.family, start_date: Date.current, user: Current.user)
      redirect_to budgets_path unless @budget&.pace
    end
end
