# Debts, bills paying them, and debt goals, for the goals spec's debt tests.
module DebtGoalsTestHelper
  def debt_family
    @debt_family ||= families(:empty)
  end

  def checking
    @checking ||= Account.create!(
      family: debt_family, name: "Checking", currency: "USD", balance: 50_000,
      accountable: Depository.new
    )
  end

  def create_loan(name: "Davivienda", owed: 10_000, currency: "USD", rate: nil, stated_as: "apr", paid: nil, day: nil)
    Account.create!(
      family: debt_family, name: name, currency: currency, balance: owed,
      accountable: Loan.new(interest_rate: rate, rate_stated_as: stated_as, interest_paid: paid, interest_day: day)
    )
  end

  def create_card(name: "Visa", owed: 2_000, currency: "USD", apr: nil, stated_as: "apr", paid: nil, day: nil)
    Account.create!(
      family: debt_family, name: name, currency: currency, balance: owed,
      accountable: CreditCard.new(apr: apr, rate_stated_as: stated_as, interest_paid: paid, interest_day: day)
    )
  end

  # A monthly bill paying `debt` from checking, in its currency unless given.
  def pay_monthly(debt, amount, day: 20, currency: debt.currency)
    debt_family.recurring_transactions.create!(
      name: "#{debt.name} payment", account: checking, destination_account: debt,
      amount: amount, currency: currency, expected_day_of_month: day,
      last_occurrence_date: Date.current, next_expected_date: Date.current,
      status: "active", manual: true
    )
  end

  def create_debt_goal(debt, target: Date.current.advance(months: 6), **attrs)
    debt_family.goals.create!(goal_type: "debt", debt_account: debt, target_date: target, **attrs)
  end

  def create_savings_goal(name, account: checking, **attrs)
    debt_family.goals.create!(
      name: name, target_amount: 5_000, currency: "USD",
      goal_accounts: [ GoalAccount.new(account: account, allocated_amount: 1) ], **attrs
    )
  end

  # A COP family's two loans in order, set 14 months ago, the first one's paid
  # down to zero since: the payoff moment's case (goals spec
  # #acceptance-paid-off).
  def paid_off_first_of_two
    debt_family.update!(currency: "COP")
    first = create_loan(name: "Loan - Prestamo Juanca", owed: 40_000_000, currency: "COP", rate: 16.8)
    second = create_loan(name: "Loan - Juanca", owed: 12_947_000, currency: "COP", rate: 12)
    pay_monthly(first, 5_500_000)
    pay_monthly(second, 900_000)
    goals = [ first, second ].map do |loan|
      create_debt_goal(loan, target: Date.current.advance(months: 6)).tap do |goal|
        goal.update_columns(created_at: Date.current.advance(months: -14).to_time)
      end
    end
    first.update!(balance: 0)
    goals.each(&:reload)
  end

  def ordered_names
    Goal::Order.new(debt_family.reload).goals.map(&:name)
  end
end
