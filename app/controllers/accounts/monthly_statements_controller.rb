# frozen_string_literal: true

class Accounts::MonthlyStatementsController < ApplicationController
  def update
    account = Current.user.accessible_accounts.find(params[:account_id])
    return unless require_account_permission!(account)

    account.update!(params.require(:account).permit(:monthly_statement))
    redirect_to account_path(account, tab: "statements")
  end
end
