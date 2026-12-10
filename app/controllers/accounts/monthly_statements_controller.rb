# frozen_string_literal: true

class Accounts::MonthlyStatementsController < ApplicationController
  def update
    account = Current.user.accessible_accounts.find(params[:account_id])
    return unless require_account_permission!(account)

    account.update!(statement_cadence: params.require(:account).permit(:statement_cadence)[:statement_cadence].presence)
    redirect_to account_path(account, tab: "statements")
  end
end
