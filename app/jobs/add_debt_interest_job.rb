# Adds the monthly Interest transaction to each active loan and card whose
# interest is added to its balance, catching up any interest day it missed.
class AddDebtInterestJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  DEBTS = [ Loan, CreditCard ].freeze

  def perform
    DEBTS.each do |debt_class|
      debt_class.interest_added
        .joins(:account).merge(Account.active)
        .includes(account: :family)
        .find_each do |debt|
          DebtInterest::AddedInterest.add_due!(debt)
        rescue StandardError => e
          Rails.logger.error("AddDebtInterestJob: #{debt_class.name} #{debt.id} failed: #{e.class}: #{e.message}")
          Sentry.capture_exception(e) if defined?(Sentry)
        end
    end
  end
end
