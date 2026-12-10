# The payoff projection of the family's debt goals (goals spec #projection):
# each debt's balance month by month, from this month, until it owes nothing
# or five years pass.
#
#   owed at month end = owed at month start + interest added
#                       - payments into the debt - rolled over
#
# Payments are the bills paying the debt's account, at their own frequency;
# this month counts only those not yet paid (RecurringTransaction::Dues).
# Interest is the debt's month's interest at its rate when its interest is
# added to the balance or is in the bank's records (debt interest spec
# #paid-how). From the month after a debt goal earlier in the order is paid
# off, its bills' payments, and any it had rolled over, count toward the next
# debt goal in the order not yet paid off. The projection counts planned
# payments alone. A payment no rate converts is left out, and the projection
# it was left out of, rolled over or not, names its currency (goals guide,
# Currencies).
class Goal::PayoffPlan
  HORIZON_MONTHS = 60

  Month = Data.define(:starts_on, :owed_start, :interest, :payments, :rolled_over, :owed_end) do
    def paid_off? = !owed_end.positive?
  end

  # `missing_rate_currencies` are those of the payments left out of it.
  Projection = Data.define(:goal, :months, :paid_off_in, :missing_rate_currencies) do
    def interest_total
      months.sum(Money.new(0, goal.currency)) { |month| month.interest }
    end
  end

  WhatIf = Data.define(:extra, :paid_off_in, :months_sooner, :interest_saved)

  def self.months_between(from_month, to_month)
    (to_month.year * 12 + to_month.month) - (from_month.year * 12 + from_month.month)
  end

  attr_reader :family, :today

  # `debt_goals` is the plan in order; by default the family's paid-off debt
  # goals still rolling their bills over, then its active debt goals in order.
  # `extra` adds an amount a month (in the goal's currency) to a goal's
  # payments.
  def initialize(family, debt_goals: nil, extra: {}, today: Date.current)
    @family = family
    @debt_goals = debt_goals
    @extra = extra
    @today = today
    @summed_missing = Set.new
  end

  def debt_goals
    @debt_goals ||= rolling_paid_off_goals + Goal::Order.new(family).debt_goals
  end

  # A goal outside the plan (paused) is projected on its own.
  def projection_for(goal)
    return projections[goal.id] if projections.key?(goal.id)
    return unless goal.debt?

    self.class.new(family, debt_goals: [ goal ], extra: @extra, today:).projection_for(goal)
  end

  # The month the last debt goal in the order is paid off; nil when any of
  # them does not reach zero within the horizon, or there is none.
  def debt_free_in
    active = debt_goals.select(&:active?)
    return if active.empty?

    months = active.map { |goal| projections[goal.id].paid_off_in }
    months.max unless months.any?(&:nil?)
  end

  def months_until(month)
    self.class.months_between(first_month, month) if month
  end

  # The currencies of payments left out anywhere in the plan: of its
  # projections and of the totals it summed.
  def missing_rate_currencies
    projections.each_value.reduce(@summed_missing) { |all, projection| all | projection.missing_rate_currencies }
  end

  # Whether the plan left out a payment no rate converts.
  def conversion_incomplete?
    missing_rate_currencies.any?
  end

  # What paying `amount` more a month (in the goal's currency) into `goal`
  # does: how much sooner it reaches zero and how much interest that saves.
  # Changes nothing.
  def with_extra(goal, amount)
    amount = Money.new(amount, goal.currency)
    base = projection_for(goal)
    tried = self.class.new(family, debt_goals: plan_for(goal), extra: @extra.merge(goal.id => amount.amount), today:)
                .projection_for(goal)

    WhatIf.new(
      extra: amount,
      paid_off_in: tried.paid_off_in,
      months_sooner: base.paid_off_in && tried.paid_off_in && self.class.months_between(tried.paid_off_in, base.paid_off_in),
      interest_saved: base.interest_total - tried.interest_total
    )
  end

  # The goal's bills' payments in a typical month, in its currency.
  def planned_monthly_payment(goal)
    sum_in(goal.currency, bills_into(goal.debt_account_id).map { |bill| Money.new(bill.monthly_equivalent_amount.amount.abs, bill.currency) })
  end

  # The amounts' total in `currency`, leaving out any no rate converts and
  # adding its currency to `missing`.
  def sum_in(currency, amounts, missing = @summed_missing)
    amounts.filter_map do |money|
      converter.convert(money, to: currency)
    rescue Money::ConversionError
      missing << money.currency.iso_code
      nil
    end.sum(Money.new(0, currency))
  end

  private
    def first_month
      today.beginning_of_month
    end

    def last_day
      first_month.advance(months: HORIZON_MONTHS - 1).end_of_month
    end

    def plan_for(goal)
      debt_goals.any? { |listed| listed.id == goal.id } ? debt_goals : [ goal ]
    end

    # Paid-off debt goals that left the order once celebrated still roll
    # their bills over to the debt goals after them.
    def rolling_paid_off_goals
      family.goals.debt.where(state: "completed").where.not(paid_off_on: nil)
            .includes(debt_account: :accountable).order(:paid_off_on, :id).to_a
    end

    def projections
      @projections ||= run
    end

    def run
      owed = debt_goals.to_h { |goal| [ goal.id, Money.new([ goal.debt_owed, 0 ].max, goal.currency) ] }
      paid_off_in = debt_goals.to_h do |goal|
        [ goal.id, (goal.debt_paid_off_on.beginning_of_month unless owed[goal.id].positive?) ]
      end
      months = debt_goals.to_h { |goal| [ goal.id, [] ] }
      missing = debt_goals.to_h { |goal| [ goal.id, Set.new ] }

      HORIZON_MONTHS.times do |index|
        starts_on = first_month.advance(months: index)
        carry = []
        carry_missing = Set.new

        debt_goals.each do |goal|
          done_in = paid_off_in[goal.id]
          if done_in && done_in < starts_on
            carry << payments(goal, starts_on, carry_missing)
            next
          end

          missing[goal.id].merge(carry_missing)
          rolled = sum_in(goal.currency, carry, missing[goal.id])
          carry = []
          carry_missing = Set.new
          month = project_month(goal, starts_on, owed[goal.id], rolled, missing[goal.id])
          months[goal.id] << month
          owed[goal.id] = month.owed_end
          paid_off_in[goal.id] = starts_on if month.paid_off?
        end
      end

      debt_goals.to_h do |goal|
        [ goal.id, Projection.new(goal: goal, months: months[goal.id], paid_off_in: paid_off_in[goal.id],
                                  missing_rate_currencies: missing[goal.id]) ]
      end
    end

    def project_month(goal, starts_on, owed_start, rolled, missing)
      interest = interest_for(goal, starts_on, owed_start)
      paid = payments(goal, starts_on, missing)
      owed_end = owed_start + interest - paid - rolled
      owed_end = Money.new(0, goal.currency) if owed_end.negative?

      Month.new(starts_on:, owed_start:, interest:, payments: paid, rolled_over: rolled, owed_end:)
    end

    # The bills paying the goal's debt due in the month, and any extra being
    # tried, in the goal's currency; the currencies of those left out join
    # `missing`.
    def payments(goal, starts_on, missing)
      due = sum_in(goal.currency, bills_into(goal.debt_account_id).flat_map do |bill|
        dues.for_series(bill)
            .select { |one| one.due_on.beginning_of_month == starts_on }
            .map { |one| Money.new(one.amount, bill.currency) }
      end, missing)
      extra = @extra[goal.id]
      extra ? due + Money.new(extra, goal.currency) : due
    end

    # None when the debt's interest is paid each month (it never reaches the
    # balance) or it has no rate. This month's counts only while its interest
    # day is still ahead: one passed is already in what it owes.
    def interest_for(goal, starts_on, owed_start)
      debt = goal.debt_account.accountable
      zero = Money.new(0, goal.currency)
      return zero unless debt.respond_to?(:monthly_interest)
      return zero if debt.interest_paid == "monthly"

      if starts_on == first_month && debt.interest_day
        return zero if debt.interest_date_in(today) < today
      end

      interest = debt.monthly_interest(owed_start, debt.yearly_rate_on(starts_on))
      interest ? Money.new(interest.amount, goal.currency) : zero
    end

    def bills_into(account_id)
      bills.fetch(account_id, [])
    end

    def bills
      @bills ||= family.recurring_transactions.active
                       .where(destination_account_id: debt_goals.map(&:debt_account_id))
                       .where(RecurringTransaction.arel_table[:amount].gt(0))
                       .includes(:recurrence_rules, :recurring_price_changes)
                       .to_a
                       .group_by(&:destination_account_id)
    end

    def dues
      @dues ||= RecurringTransaction::Dues.new(bills.values.flatten, from: today, through: last_day)
    end

    def converter
      @converter ||= Goal::CurrencyConverter.new
    end
end
