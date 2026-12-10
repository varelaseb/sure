# frozen_string_literal: true

class AccountStatements::StatementDaysController < ApplicationController
  def update
    unless AccountStatement.statement_manager?(Current.user)
      redirect_to accounts_path, alert: t("accounts.not_authorized")
      return
    end

    if Current.family.update(statement_day: params.require(:statement_day).permit(:day)[:day].presence)
      redirect_to account_statements_path, notice: t(".success")
    else
      redirect_to account_statements_path, alert: t(".invalid")
    end
  end
end
