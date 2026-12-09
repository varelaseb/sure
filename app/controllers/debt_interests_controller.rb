# A debt's Interest settings edited on their own, from the Interest card on
# the debt's overview (the card prototype direction).
class DebtInterestsController < ApplicationController
  before_action :set_account

  def edit
  end

  def update
    if @account.accountable.update(interest_params)
      flash[:notice] = t("debt_interest.update.success")
      back = account_path(@account, tab: "overview", interest_direction: "card")
      respond_to do |format|
        format.html { redirect_to back }
        # Submitted through Turbo from the modal: refresh the page it opened on, as the account edit does.
        format.turbo_stream { render turbo_stream: turbo_stream.action(:redirect, back) }
      end
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = Current.user.accessible_accounts.where(accountable_type: %w[Loan CreditCard]).find(params[:account_id])
      require_account_permission!(@account)
    end

    def interest_params
      params.require(:account).require(:accountable_attributes)
            .permit(:interest_rule, :interest_day, :interest_added_by_sure, @account.accountable.class.fixed_yearly_rate_attribute)
    end
end
