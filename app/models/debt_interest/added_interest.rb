# Adds the Interest transactions a debt whose interest is added to its balance
# is due: one per month, dated its interest day, of what the debt owed at the
# start of that day times the month's rate. The debt keeps the last interest
# day it added (interest_added_through), so each month is added once, a day
# missed is added on the next run, and an Interest transaction the user
# deletes stays gone. A month's transaction also carries a key unique per
# account (entries' source and external_id), so a run racing another adds it
# once.
class DebtInterest::AddedInterest
  SOURCE = "debt_interest".freeze

  def self.add_due!(debt, as_of: debt.account.family.local_date)
    new(debt).add_due!(as_of: as_of)
  end

  def initialize(debt)
    @debt = debt
    @account = debt.account
  end

  # Returns the entries it added.
  def add_due!(as_of:)
    return [] unless debt.interest_added?

    added = []
    through = nil
    debt.interest_dates_through(as_of).each do |date|
      next if added_through?(date)

      owed = owed_at_start_of(date)
      next if owed.nil?

      through = date
      # Balances read here predate this run's own entries.
      owed += added.sum { |entry| entry.date < date ? entry.amount : 0 }
      interest = debt.monthly_interest(owed, debt.yearly_rate_on(date))
      next unless interest&.amount&.positive?

      entry = create_entry(date, interest)
      added << entry if entry
    end

    debt.update_column(:interest_added_through, through) if through
    account.sync_later(window_start_date: added.map(&:date).min) if added.any?
    added
  end

  private
    attr_reader :debt, :account

    # Whole months: an interest day moved later in a month already added
    # adds nothing more that month.
    def added_through?(date)
      debt.interest_added_through.present? && date <= debt.interest_added_through.end_of_month
    end

    def key_for(date)
      "interest-#{date.strftime('%Y-%m')}"
    end

    # What the debt owed when the day began: that day's opening balance, or
    # the closing balance of the last day before it. nil before any balance
    # is known, so the month waits for one while no later month has one.
    def owed_at_start_of(date)
      balance = account.balances.where(currency: account.currency).where(date: ..date).order(date: :desc).first
      return if balance.nil?

      balance.date == date ? balance.start_balance : balance.end_balance
    end

    # A savepoint, so losing the race leaves any enclosing transaction usable.
    def create_entry(date, interest)
      Entry.transaction(requires_new: true) do
        account.entries.create!(
          date: date,
          amount: interest.amount,
          currency: account.currency,
          name: I18n.t("debt_interest.added_interest.name", locale: account.family.locale.presence || I18n.default_locale),
          source: SOURCE,
          external_id: key_for(date),
          entryable: Transaction.new
        )
      end
    rescue ActiveRecord::RecordNotUnique
      nil
    rescue ActiveRecord::RecordInvalid => e
      raise unless e.record.errors.of_kind?(:external_id, :taken)
    end
end
