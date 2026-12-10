# Builds the cash forecast tests' families, one per acceptance criterion's
# Given, each with one admin, inside the test that asks for it, so no other
# test meets their accounts, bills or currencies.
module CashForecastFamilies
  Built = Struct.new(:family, :user, :accounts, :series, :goals, keyword_init: true)

  # account: [ name, balance, currency, accountable ]
  # series: [ account, name, amount, day of month, yearly month (nil for monthly), account it pays ]
  # entries: account => [ [ amount, days ago ] ], counted transactions
  # goals, in order: [ :debt, account, target months away ] or [ :savings, name, target, account ]
  SCENARIOS = {
    forecast: {
      accounts: {
        checking: [ "Forecast Checking", 3000, "USD", -> { Depository.new(subtype: "checking") } ],
        savings: [ "Forecast Savings", 2000, "USD", -> { Depository.new(subtype: "savings") } ]
      },
      series: {
        salary: [ :checking, "Salary", -4000, 25 ],
        rent: [ :checking, "Rent", 1500, 1 ],
        utilities: [ :checking, "Utilities", 200, 15 ]
      }
    },
    forecast_yearly: {
      accounts: { checking: [ "Yearly Bill Checking", 5000, "USD", -> { Depository.new(subtype: "checking") } ] },
      series: {
        salary: [ :checking, "Salary", -3000, 10 ],
        tuition: [ :checking, "Tuition", 6000, 15, -> { Date.current.advance(months: 3).month } ]
      }
    },
    forecast_not_cash: {
      accounts: {
        checking: [ "Not Cash Checking", 2500, "USD", -> { Depository.new(subtype: "checking") } ],
        card: [ "Not Cash Card", 800, "USD", -> { CreditCard.new(available_credit: 4200) } ],
        investment: [ "Not Cash Brokerage", 10000, "USD", -> { Investment.new } ]
      }
    },
    forecast_cop: {
      currency: "CAD",
      accounts: {
        checking: [ "CAD Chequing", 1000, "CAD", -> { Depository.new(subtype: "checking") } ],
        savings: [ "COP Ahorros", 4_000_000, "COP", -> { Depository.new(subtype: "savings") } ]
      }
    },
    # forecast_cop for an owner whose Converted amounts are on Market, with
    # credit to fall back on in COP too.
    forecast_cop_market: {
      currency: "CAD",
      converted_amounts: "market",
      accounts: {
        checking: [ "Market CAD Chequing", 1000, "CAD", -> { Depository.new(subtype: "checking") } ],
        savings: [ "Market COP Ahorros", 4_000_000, "COP", -> { Depository.new(subtype: "savings") } ],
        card: [ "Market COP Tarjeta", 0, "COP", -> { CreditCard.new(available_credit: 2_000_000) } ]
      }
    },
    # The card's available credit covers every month the family runs below zero.
    forecast_short: {
      accounts: {
        checking: [ "Short Checking", 1000, "USD", -> { Depository.new(subtype: "checking") } ],
        card: [ "Short Card", 0, "USD", -> { CreditCard.new(available_credit: 6000) } ]
      },
      series: { salary: [ :checking, "Salary", -3000, 28 ], rent: [ :checking, "Rent", 3500, 28 ] }
    },
    # The card's available credit covers only the first months below zero.
    forecast_out_of_credit: {
      accounts: {
        checking: [ "Out Of Credit Checking", 1000, "USD", -> { Depository.new(subtype: "checking") } ],
        card: [ "Out Of Credit Card", 0, "USD", -> { CreditCard.new(available_credit: 2000) } ]
      },
      series: { salary: [ :checking, "Salary", -3000, 28 ], rent: [ :checking, "Rent", 3500, 28 ] }
    },
    # The line of credit covers every month the family runs below zero.
    forecast_credit_line: {
      accounts: {
        checking: [ "Line Of Credit Checking", 1000, "USD", -> { Depository.new(subtype: "checking") } ],
        loan: [ "Home Equity Line", 20000, "USD",
                -> { Loan.new(subtype: "line_of_credit", interest_rate: 7.2, rate_type: "variable", available_credit: 6000) } ]
      },
      series: { salary: [ :checking, "Salary", -3000, 28 ], rent: [ :checking, "Rent", 3500, 28 ] }
    },
    # Two debt goals in order: the monthly bill pays off the car loan within
    # the year, the student loan only after it.
    forecast_debt_goals: {
      accounts: {
        checking: [ "Debt Goals Checking", 3000, "USD", -> { Depository.new(subtype: "checking") } ],
        car: [ "Car Loan", 2000, "USD", -> { Loan.new } ],
        student: [ "Student Loan", 9000, "USD", -> { Loan.new } ]
      },
      series: {
        salary: [ :checking, "Salary", -4000, 25 ],
        car_payment: [ :checking, "Car payment", 500, 20, nil, :car ],
        student_payment: [ :checking, "Student loan payment", 300, 20, nil, :student ]
      },
      goals: { car: [ :debt, :car, 6 ], student: [ :debt, :student, 24 ] }
    },
    # A savings goal whose pace, $1,000 a month into savings, reaches its
    # $8,000 target six months from now.
    forecast_savings_goal: {
      accounts: {
        checking: [ "Savings Goal Checking", 3000, "USD", -> { Depository.new(subtype: "checking") } ],
        savings: [ "Savings Goal Savings", 2000, "USD", -> { Depository.new(subtype: "savings") } ]
      },
      series: { salary: [ :checking, "Salary", -4000, 25 ] },
      entries: { savings: [ [ -1000, 10 ], [ -1000, 40 ], [ -1000, 70 ] ] },
      goals: { emergency: [ :savings, "Emergency fund", 8000, :savings ] }
    },
    forecast_no_cash: {
      accounts: { investment: [ "No Cash Brokerage", 10000, "USD", -> { Investment.new } ] }
    }
  }.freeze

  # The scenario's family, built on the test's first ask.
  def forecast_family(name)
    (@forecast_families ||= {})[name] ||= build_forecast_family(name)
  end

  def forecast_for(name)
    built = forecast_family(name)
    CashForecast.new(built.family, user: built.user)
  end

  private
    def build_forecast_family(name)
      scenario = SCENARIOS.fetch(name)
      family = Family.create!(name: name.to_s.titleize, currency: scenario.fetch(:currency, "USD"))
      family.create_subscription!(status: "active", stripe_id: "test_#{name}")
      user = family.users.create!(
        email: "#{name}@example.com", first_name: "Fran", last_name: name.to_s.camelize,
        password: user_password_test, role: "admin", onboarded_at: 3.days.ago,
        show_sidebar: true, show_ai_sidebar: false, ui_layout: "dashboard",
        converted_amounts: scenario.fetch(:converted_amounts, "conservative")
      )
      accounts = scenario.fetch(:accounts).transform_values do |(account_name, balance, currency, accountable)|
        family.accounts.create!(name: account_name, balance: balance, currency: currency, owner: user,
                                accountable: accountable.call)
      end
      series = scenario.fetch(:series, {}).transform_values do |(account, series_name, amount, day, yearly_month, pays)|
        create_forecast_series(family, accounts.fetch(account), series_name, amount, day, yearly_month&.call, accounts[pays])
      end
      scenario.fetch(:entries, {}).each do |account, entries|
        entries.each do |amount, days_ago|
          accounts.fetch(account).entries.create!(name: "Deposit", amount: amount, currency: "USD",
                                                  date: days_ago.days.ago.to_date, entryable: Transaction.new)
        end
      end
      goals = scenario.fetch(:goals, {}).transform_values do |(type, *details)|
        create_forecast_goal(family, accounts, type, *details)
      end

      Built.new(family: family, user: user, accounts: accounts, series: series, goals: goals)
    end

    def create_forecast_goal(family, accounts, type, *details)
      if type == :debt
        account, months_away = details
        family.goals.create!(goal_type: "debt", debt_account: accounts.fetch(account),
                             target_date: Date.current.advance(months: months_away))
      else
        name, target, account = details
        family.goals.create!(name: name, target_amount: target, currency: "USD",
                             goal_accounts: [ GoalAccount.new(account: accounts.fetch(account)) ])
      end
    end

    def create_forecast_series(family, account, name, amount, day, yearly_month, pays = nil)
      last_month = Date.current.beginning_of_month.advance(months: -1)
      series = family.recurring_transactions.new(
        account: account, destination_account: pays, name: name, amount: amount, currency: account.currency,
        bill_type: amount.negative? ? "income" : "bill", expected_day_of_month: day,
        anchor_date: last_month.change(day: day), last_occurrence_date: last_month.change(day: day),
        next_expected_date: Date.current.beginning_of_month.change(day: day), status: "active", manual: true
      )
      if yearly_month
        series.recurrence_rules.new(frequency: "yearly", interval: 1, month_of_year: yearly_month,
                                    day_of_month: day, position: 0)
      end
      series.save!
      series
    end
end
