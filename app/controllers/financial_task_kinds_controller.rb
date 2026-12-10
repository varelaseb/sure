# Adds, renames and removes the family's task kinds, each with the bills it pays.
class FinancialTaskKindsController < ApplicationController
  before_action :require_admin!
  before_action :set_kind, only: %i[edit update destroy]
  before_action :set_payable_bills, only: %i[new create edit update]

  def new
    @kind = Current.family.financial_task_kinds.new
  end

  def create
    @kind = Current.family.financial_task_kinds.new(name: kind_params[:name])
    @kind.bills = selected_bills

    if @kind.save
      redirect_to financial_tasks_path
    else
      redirect_to financial_tasks_path, alert: @kind.errors.full_messages.to_sentence
    end
  end

  def edit
  end

  def update
    saved = FinancialTaskKind.transaction do
      @kind.update(name: kind_params[:name]) && (@kind.bills = selected_bills)
    end

    if saved
      redirect_to financial_tasks_path
    else
      redirect_to financial_tasks_path, alert: @kind.errors.full_messages.to_sentence
    end
  end

  def destroy
    @kind.destroy!
    redirect_to financial_tasks_path
  end

  private
    def set_kind
      @kind = Current.family.financial_task_kinds.find(params[:id])
    end

    def set_payable_bills
      @payable_bills = FinancialTaskKind.payable_bills(Current.family, user: Current.user, kind: @kind)
                                        .includes(:merchant).to_a
                                        .sort_by { |bill| bill.display_name.to_s.downcase }
    end

    def kind_params
      params.require(:financial_task_kind).permit(:name, bill_ids: [])
    end

    # Only bills this kind may pay; anything else in the form is ignored.
    def selected_bills
      ids = Array(kind_params[:bill_ids]).compact_blank
      @payable_bills.select { |bill| bill.id.in?(ids) }
    end
end
