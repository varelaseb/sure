# The monthly Interest bill of a loan or card whose interest is paid each
# month: one recurring bill, due on the debt's interest day, of its current
# balance times the month's rate. It is paid from cash, so it has no account
# and no destination, and the debt's balance never moves with it.
class DebtInterest::Bill
  def self.refresh(debt)
    new(debt).refresh
  end

  attr_reader :debt

  def initialize(debt)
    @debt = debt
  end

  # Brings the bill in line with the debt: made when its interest becomes
  # paid each month, its amount, day and currency kept current, and ended
  # once its interest is paid another way, or it owes nothing.
  def refresh
    return if account.nil?

    RecurringTransaction.transaction do
      bill = live_bill
      amount = interest

      if amount.nil? || !amount.positive?
        bill&.update!(status: "ended")
      elsif bill
        update(bill, amount)
      else
        create(amount)
      end
    end
  end

  private
    # Looked up, not read through the association: a debt saved before its
    # account exists would otherwise cache it as missing.
    def account
      @account ||= Account.find_by(accountable: debt)
    end

    def family
      account.family
    end

    # On the family's calendar, as added interest is.
    def next_interest_date
      debt.next_interest_date(as_of: family.local_date)
    end

    def live_bill
      RecurringTransaction.lock.where.not(status: "ended").find_by(debt_account_id: account.id)
    end

    # Read from the row: a sync, or the edit form, writes the balance through
    # another instance of the account than the debt's.
    def interest
      return unless debt.interest_paid == "monthly"

      balance, status = Account.where(id: account.id).pick(:balance, :status)
      return unless Account::VISIBLE_STATUSES.include?(status)

      debt.monthly_interest(balance, debt.yearly_rate_on(next_interest_date))
    end

    def create(amount)
      due = next_interest_date
      bill = family.recurring_transactions.new(
        debt_account: account,
        name: I18n.t("debt_interest.bill.name", debt: account.name, locale: family.locale.presence || I18n.default_locale),
        bill_type: "bill",
        amount: amount.amount,
        currency: amount.currency.iso_code,
        status: "active",
        manual: true,
        occurrence_count: 0,
        dedup_scope: "debt_interest:#{account.id}",
        expected_day_of_month: debt.interest_day,
        anchor_date: due,
        last_occurrence_date: due,
        next_expected_date: due
      )
      schedule(bill, due)
      bill.save!
    end

    def update(bill, amount)
      bill.assign_attributes(amount: amount.amount, currency: amount.currency.iso_code)
      if bill.expected_day_of_month != debt.interest_day
        due = next_interest_date
        bill.assign_attributes(expected_day_of_month: debt.interest_day, anchor_date: due, next_expected_date: due)
        schedule(bill, due)
      end
      bill.save! if bill.changed? || bill.recurrence_rules.any?(&:changed_for_autosave?)
    end

    def schedule(bill, due)
      RecurringTransaction::FrequencyPreset.apply(bill, preset: "monthly", day_of_month: debt.interest_day, once_on: due)
    end
end
