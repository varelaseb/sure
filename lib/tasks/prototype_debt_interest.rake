namespace :prototype do
  desc "Development only: a CAD family with a COP loan on Colombia's usury rate and two cards with interest settings"
  task debt_interest: :environment do
    abort "prototype:debt_interest runs in development only" unless Rails.env.development?

    email = ENV.fetch("PROTOTYPE_SIGN_IN_EMAIL", "interest@example.com")
    today = Date.current
    ids = {
      family: "24000000-0000-4000-8000-000000000000",
      loan: "24000000-0000-4000-8000-000000000001",
      cibc: "24000000-0000-4000-8000-000000000002",
      rappi: "24000000-0000-4000-8000-000000000003",
      chequing: "24000000-0000-4000-8000-000000000004",
      loan_interest: "24000000-0000-4000-8000-000000000010"
    }

    ActiveRecord::Base.transaction do
      User.find_by(email: email)&.family&.destroy!
      Family.find_by(id: ids[:family])&.destroy!

      family = Family.create!(id: ids[:family], name: "Restrepo family", currency: "CAD", locale: "en", country: "CA",
                              timezone: "America/Toronto", date_format: "%Y-%m-%d", auto_sync_on_login: false)
      family.users.create!(email: email, first_name: "Camila", last_name: "Restrepo", role: "admin",
                           password: SecureRandom.hex(16), onboarded_at: Time.current, show_ai_sidebar: false)

      (0..5).each do |back|
        ExchangeRate.find_or_create_by!(from_currency: "COP", to_currency: "CAD", date: today - back) { |rate| rate.rate = 0.000336 }
      end

      ColombiaUsuryRate.store(today.prev_month, "29.43")
      ColombiaUsuryRate.store(today, "29.27")

      opened = today.beginning_of_month.advance(months: -3)
      open_account = ->(id, name, balance, currency, accountable) {
        account = family.accounts.create!(id: id, name: name, balance: balance, currency: currency, accountable: accountable)
        result = Account::OpeningBalanceManager.new(account).set_opening_balance(balance: balance, date: opened)
        raise result.error if result.error
        account
      }

      open_account.call(ids[:chequing], "RBC Chequing", 4_200, "CAD", Depository.new(subtype: "checking"))

      # The loan owed `owed` on last month's interest day and was charged that
      # month's usury rate, which brings it to 20,000,000 today.
      last_rate = ColombiaUsuryRate.for(today.prev_month).monthly_rate
      owed = (20_000_000 / (1 + last_rate)).round
      loan = Loan.new(subtype: "line_of_credit", rate_type: "variable", start_date: opened, initial_balance: owed,
                      interest_rule: "colombia_usury", interest_day: 14, interest_added_by_sure: true)
      loan_account = open_account.call(ids[:loan], "Bancolombia credit line", owed, "COP", loan)
      loan_account.entries.create!(id: ids[:loan_interest], date: loan.interest_date_in(today.prev_month), amount: 20_000_000 - owed, currency: "COP",
                                   name: "Interest", entryable: Transaction.new)

      open_account.call(ids[:cibc], "CIBC Visa", 3_000, "CAD",
                        CreditCard.new(apr: 24, statement_close_day: 20, due_day: 12,
                                       interest_rule: "fixed", interest_day: 20, interest_added_by_sure: true))
      open_account.call(ids[:rappi], "RappiCard", 1_250_000, "COP",
                        CreditCard.new(apr: 28, statement_close_day: 5, due_day: 22,
                                       interest_rule: "fixed", interest_day: 5, interest_added_by_sure: false))

      family.accounts.each { |account| Balance::Materializer.new(account, strategy: :forward).materialize_balances }

      puts "Seeded #{family.name} for #{email}"
    end
  end
end
