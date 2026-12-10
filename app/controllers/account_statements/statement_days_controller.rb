# frozen_string_literal: true

class AccountStatements::StatementDaysController < ApplicationController
  def update
    unless AccountStatement.statement_manager?(Current.user)
      redirect_to accounts_path, alert: t("accounts.not_authorized")
      return
    end

    if Current.family.update_statement_day(params.dig(:statement_day, :day))
      redirect_to account_statements_path(params.permit(:due_direction)), notice: t(".success")
    else
      redirect_to account_statements_path(params.permit(:due_direction)), alert: t(".invalid")
    end
  end
end
