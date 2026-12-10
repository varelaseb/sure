namespace :prototype do
  desc "Development only: a COP family on the monthly statements, statement day 5, last month not in"
  task monthly_statements: :environment do
    abort "prototype:monthly_statements runs in development only" unless Rails.env.local?

    email = ENV.fetch("PROTOTYPE_SIGN_IN_EMAIL", "statements@example.com")
    id = ->(n) { format("51000000-0000-4000-8000-%012d", n) }
    last_month = Date.current.prev_month.beginning_of_month

    ActiveRecord::Base.transaction do
      User.find_by(email: email)&.family&.destroy!
      Family.find_by(id: id.call(100))&.destroy!

      family = Family.create!(id: id.call(100), name: "Restrepo family", currency: "COP", locale: "en", country: "CO",
                              timezone: "America/Bogota", date_format: "%Y-%m-%d", auto_sync_on_login: false)
      family.users.create!(email: email, first_name: "Camila", last_name: "Restrepo", role: "admin",
                           password: SecureRandom.hex(16), onboarded_at: Time.current, show_ai_sidebar: false)
      family.update_statement_day(5)

      account = ->(n, name, balance, accountable, monthly:) {
        family.accounts.create!(id: id.call(n), name: name, balance: balance, currency: "COP",
                                accountable: accountable, monthly_statement: monthly)
      }
      accounts = [
        account.call(1, "Bancolombia Ahorros", 8_450_000, Depository.new(subtype: "savings"), monthly: true),
        account.call(2, "RappiCard", 1_230_000, CreditCard.new, monthly: true),
        account.call(3, "Bancolombia Mastercard Black", 3_870_000, CreditCard.new, monthly: true),
        account.call(4, "Bancolombia Visa Platinum", 940_000, CreditCard.new, monthly: false)
      ]

      # The two months before last are in; last month is not, for any account.
      accounts.each do |acct|
        [ 2, 1 ].each do |back|
          month = last_month.advance(months: -back)
          content = "date,description,amount\n#{month.change(day: 15)},Synthetic statement line for #{acct.name},10000\n"
          upload = AccountStatement::PreparedUpload.new(
            content: content, filename: "#{acct.name.parameterize}-#{month.strftime('%Y-%m')}.csv", content_type: "text/csv",
            byte_size: content.bytesize, checksum: Digest::MD5.base64digest(content), content_sha256: Digest::SHA256.hexdigest(content)
          )
          statement = AccountStatement.create_from_prepared_upload!(family: family, account: acct, prepared_upload: upload)
          statement.update!(period_start_on: month, period_end_on: month.end_of_month)
        end
      end

      puts "Seeded #{family.name} for #{email}"
    end
  end
end
