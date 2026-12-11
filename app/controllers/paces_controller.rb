# The pace screen the pace card opens (docs/specs/spending-pace.spec.html#behind):
# the month's verdict, then every category by its own pace.
class PacesController < ApplicationController
  before_action :set_budget

  def show
    @budget.sync_budget_categories
    @breakdown = Budget::PaceBreakdown.new(@budget)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end

  private
    # The budget Home's pace card reads; with none to pace, the card already
    # asks for one on Budgets.
    def set_budget
      @budget = Budget.find_existing(Current.family, start_date: Date.current, user: Current.user)
      redirect_to budgets_path unless @budget&.pace
    end
end
