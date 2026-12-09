namespace :prototype do
  desc "Development only: a CAD family with CAD and COP cash, a salary, monthly bills, a loan payment, a yearly bill, and a card and line of credit to fall back on"
  task cash_forecast: :environment do
    abort "prototype:cash_forecast runs in development only" unless Rails.env.development?

    email = ENV.fetch("PROTOTYPE_SIGN_IN_EMAIL", "forecast@example.com")
    today = Date.current

    ActiveRecord::Base.transaction do
      User.find_by(email: email)&.family&.destroy!

      family = Family.create!(name: "Ortiz family", currency: "CAD", locale: "en", country: "CA",
                              timezone: "America/Toronto", date_format: "%Y-%m-%d", auto_sync_on_login: false)
      user = family.users.create!(email: email, first_name: "Lucia", last_name: "Ortiz", role: "admin",
                                  password: SecureRandom.hex(16), onboarded_at: Time.current,
                                  show_ai_sidebar: false)

      chequing = family.accounts.create!(name: "RBC Chequing", balance: 620, currency: "CAD",
                                         accountable: Depository.new(subtype: "checking"))
      family.accounts.create!(name: "Tangerine Savings", balance: 900, currency: "CAD",
                              accountable: Depository.new(subtype: "savings"))
      family.accounts.create!(name: "Bancolombia Ahorros", balance: 1_800_000, currency: "COP",
                              accountable: Depository.new(subtype: "savings"))
      loan = family.accounts.create!(name: "Car loan", balance: 14_200, currency: "CAD", accountable: Loan.new)
      # Credit to fall back on: enough to cover the first months below zero, not the last.
      family.accounts.create!(name: "TD Visa Infinite", balance: 1_300, currency: "CAD",
                              accountable: CreditCard.new(available_credit: 1_500))
      # A fixed id, so the line of credit mockup can name its edit form.
      family.accounts.create!(id: "6f3e2a10-5c1d-4b7e-9a42-0c22a0b0f522", name: "Scotia home equity line", balance: 45_500, currency: "CAD",
                              accountable: Loan.new(subtype: "line_of_credit", available_credit: 4_500))

      (0..5).each do |back|
        ExchangeRate.find_or_create_by!(from_currency: "COP", to_currency: "CAD", date: today - back) { |rate| rate.rate = 0.000336 }
      end

      groceries = family.categories.create!(name: "Groceries", color: "#4da568", lucide_icon: "shopping-basket")
      housing = family.categories.create!(name: "Housing", color: "#6471eb", lucide_icon: "house")
      utilities = family.categories.create!(name: "Utilities", color: "#db5a54", lucide_icon: "plug")
      childcare = family.categories.create!(name: "Childcare", color: "#e99537", lucide_icon: "baby")

      # Six months of history, so the typical month has income and spending.
      (1..6).each do |back|
        month = today.beginning_of_month.advance(months: -back)
        add = ->(day, amount, name, category = nil) {
          chequing.entries.create!(date: month.change(day: day), amount: amount, currency: "CAD", name: name,
                                   entryable: Transaction.new(category: category))
        }
        add.call(25, -4_600, "Payroll - Northwind")
        add.call(1, 2_350, "Rent - Maple Property", housing)
        add.call(15, 540, "Car loan payment")
        add.call(3, 1_600, "Daycare - Little Maples", childcare)
        add.call(12, 85, "Rogers wireless", utilities)
        add.call(18, 145, "Hydro Ottawa", utilities)
        add.call(20, 80, "Bell internet", utilities)
        [ 4, 11, 19, 26 ].each { |day| add.call(day, 210 + rand(60), "Loblaws", groceries) }
      end

      declare = ->(name, amount, due, preset, income: false, category: nil) {
        bill = RecurringTransaction::DeclaredBill.new(family: family, user: user, attrs: {
          name: name, amount: amount, account_id: chequing.id, first_due_on: due.to_s,
          frequency_preset: preset, is_income: income, category_id: category&.id
        }).build
        RecurringTransaction::DeclaredBill.save(bill) || raise(bill.errors.full_messages.to_sentence)
      }
      next_on = ->(day) { (d = today.change(day: day)) >= today ? d : d.next_month }

      declare.call("Payroll - Northwind", 4_600, next_on.call(25), "monthly", income: true)
      declare.call("Rent - Maple Property", 2_350, next_on.call(1), "monthly", category: housing)
      declare.call("Daycare - Little Maples", 1_600, next_on.call(3), "monthly", category: childcare)
      declare.call("Rogers wireless", 85, next_on.call(12), "monthly", category: utilities)
      declare.call("Hydro Ottawa", 145, next_on.call(18), "monthly", category: utilities)
      declare.call("Bell internet", 80, next_on.call(20), "monthly", category: utilities)
      declare.call("University tuition", 8_200, today.beginning_of_month.advance(months: 2).change(day: 15), "annual")

      loan_payment = family.recurring_transactions.new(
        name: "Car loan payment", amount: 540, currency: "CAD", account: chequing, destination_account: loan,
        status: "active", manual: true, occurrence_count: 0, expected_day_of_month: 15,
        anchor_date: next_on.call(15), next_expected_date: next_on.call(15), last_occurrence_date: next_on.call(15)
      )
      RecurringTransaction::FrequencyPreset.apply(loan_payment, preset: "monthly", day_of_month: 15)
      loan_payment.save!

      puts "Seeded #{family.name} for #{email}"
    end
  end
end
