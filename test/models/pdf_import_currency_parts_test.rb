require "test_helper"

# A card statement with a peso and a dollar side, uploaded once for one of the card's two
# accounts: each account is filled from its currency's part, and the month is in for both.
class PdfImportCurrencyPartsTest < ActiveSupport::TestCase
  include EntriesTestHelper

  NOVEMBER = Date.new(2026, 11, 1)

  setup do
    travel_to Date.new(2026, 12, 9)
    @family = families(:statements_family)
    # One card with a peso side and a dollar side, as two accounts; its statement covers both.
    # Made here, not in fixtures, so no other test's family holds a second currency.
    @cop = card("Bancolombia Mastercard 4417 COP", "COP", 1_250_000)
    @usd = card("Bancolombia Mastercard 4417 USD", "USD", 320)
    @family.update!(statement_day: 5)
  end

  test "the other currency's part goes to the card's own account, not another account of the bank in that currency" do
    savings = @family.accounts.create!(name: "Bancolombia Ahorros USD", balance: 900, currency: "USD", accountable: Depository.new(subtype: "savings"))
    @usd.destroy!

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
    assert_empty savings.account_statements
    assert_equal %w[COP COP], import.rows.map(&:currency)
  end

  test "a card of the bank in that currency with other last four digits gets no part" do
    @usd.update!(name: "Bancolombia Visa 9021 USD")

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
  end

  test "two cards the hints cannot tell apart get no part" do
    card("Bancolombia Mastercard 4417 USD", "USD", 0)

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
  end

  test "two dollar cards of the bank with no digits in their names get no part" do
    @usd.update!(name: "Bancolombia Mastercard USD")
    card("Bancolombia Visa USD", "USD", 0)

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
  end

  test "a card with no account in the other currency files no part on another card of the bank" do
    @cop.update!(name: "Bancolombia Mastercard COP")
    @usd.destroy!
    card("Bancolombia Visa COP", "COP", 0)
    visa_usd = card("Bancolombia Visa USD", "USD", 0)

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
    assert_empty visa_usd.account_statements
  end

  test "a card whose name shows the statement's last four files no part on a card that does not show them" do
    @usd.destroy!
    card("Bancolombia Visa COP", "COP", 0)
    visa_usd = card("Bancolombia Visa USD", "USD", 0)

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
    assert_empty visa_usd.account_statements
  end

  test "the statement's last four digits pick the card out of two dollar cards of the bank" do
    card("Bancolombia Visa USD", "USD", 0)

    import = read(two_currency_extraction)

    assert_equal @usd, import.account_statement.currency_parts.sole.account
  end

  test "a card's two accounts with no digits in their names get the part" do
    @cop.update!(name: "Bancolombia Mastercard COP")
    @usd.update!(name: "Bancolombia Mastercard USD")

    import = read(two_currency_extraction)

    assert_equal @usd, import.account_statement.currency_parts.sole.account
    assert_equal %w[COP USD], import.rows.map(&:currency).sort
  end

  test "a statement with no account number finds the card's other account, never reading a year in its file name" do
    import = read(two_currency_extraction.merge(account_number: nil))

    assert_match "2026", import.account_statement.filename
    assert_equal @usd, import.account_statement.currency_parts.sole.account
  end

  test "one upload fills each account from its currency's part and puts the month in for both" do
    assert_equal [ @cop, @usd ], AccountStatement::ToUpload.new(@family).rows.map(&:account)

    import = read(two_currency_extraction)
    import.publish

    assert import.reload.complete?
    assert_equal [ [ "EXITO POBLADO", 250_000, "COP" ] ], @cop.entries.map { [ _1.name, _1.amount.to_i, _1.currency ] }
    assert_equal [ [ "AMAZON.COM", 20, "USD" ] ], @usd.entries.map { [ _1.name, _1.amount.to_i, _1.currency ] }

    part = @usd.account_statements.sole
    assert_equal import.account_statement, part.source_statement
    assert_equal [ "USD", NOVEMBER, NOVEMBER.end_of_month, 300, 320 ],
                 [ part.currency, part.period_start_on, part.period_end_on, part.opening_balance.to_i, part.closing_balance.to_i ]
    assert_equal part, @usd.entries.sole.reconciled_by_statement

    assert_empty AccountStatement::ToUpload.new(@family).rows
    [ @cop, @usd ].each { |account| assert november(account).covered?, "#{account.name} shows November covered" }
  end

  test "an entry the other account already holds is reconciled against its part, not offered again" do
    existing = create_transaction(account: @usd, date: Date.new(2026, 11, 14), amount: 20, currency: "USD", name: "Amazon")

    import = read(two_currency_extraction)

    assert_equal [ "EXITO POBLADO" ], import.rows.map(&:name)
    assert_equal @usd.account_statements.sole, existing.reload.reconciled_by_statement
    assert_equal [ existing ], import.already_recorded_entries.to_a
  end

  test "reverting takes the entries out of both accounts and offers both rows again" do
    import = read(two_currency_extraction)
    import.publish

    import.revert

    assert_empty @cop.entries.reload
    assert_empty @usd.entries.reload
    assert_equal %w[COP USD], import.reload.rows.map(&:currency).sort
    assert november(@usd).covered?, "the statement is still in"
  end

  test "moving the import to the dollar account puts the peso part on the peso account" do
    import = read(two_currency_extraction)

    assert import.assign_account!(@usd)

    assert_equal @usd, import.account_statement.reload.account
    part = import.account_statement.currency_parts.sole
    assert_equal [ @cop, "COP" ], [ part.account, part.currency ]
    assert_equal [ [ "COP", "EXITO POBLADO" ], [ "USD", "AMAZON.COM" ] ], import.rows.map { [ _1.currency, _1.name ] }.sort
  end

  test "a currency no account of the family is in stays with the import's account" do
    @usd.destroy!

    import = read(two_currency_extraction)

    assert_empty import.account_statement.currency_parts
    assert_equal %w[COP COP], import.rows.map(&:currency)
  end

  test "a statement in one currency files no part" do
    import = read(two_currency_extraction.merge(other_currencies: [], transactions: [ purchase("2026-11-08", "EXITO POBLADO", -250_000.0, nil) ]))

    assert_empty import.account_statement.currency_parts
    assert_equal %w[COP], import.rows.map(&:currency)
  end

  test "publishing needs write access to the other currency's account" do
    import = read(two_currency_extraction)
    member = @family.users.create!(first_name: "Ana", email: "ana@example.com", password: "password123", role: :member)
    @cop.share_with!(member, permission: "full_control")

    assert_not import.accounts_writable_by?(member)
  end

  private
    def card(name, currency, balance)
      @family.accounts.create!(name:, balance:, currency:, owner: users(:statements_owner), statement_cadence: "monthly",
                               accountable: CreditCard.new(available_credit: 1_000))
    end

    def read(extraction)
      statement = AccountStatement.create_from_upload!(
        family: @family, account: @cop,
        file: uploaded_file(filename: "bancolombia_card_2026_11.pdf", content_type: "application/pdf",
                            content: file_fixture("statements/bancolombia_card_2026_11.pdf").binread)
      )
      import = PdfImport.create_from_statement!(statement:)
      import.update!(document_type: "credit_card_statement")
      Ai::PdfReading.any_instance.stubs(:model).returns(nil)
      Ai::PdfReading.any_instance.stubs(:extract)
                    .returns(Ai::PdfReading::Outcome.new(value: extraction, way: :text, route: nil, checks: nil, attempts: []))

      import.extract_transactions
      import.generate_rows_from_extracted_data
      import.sync_mappings
      import.reload
    end

    def two_currency_extraction
      {
        bank_name: "Bancolombia", account_holder: nil, account_number: "4417", currency: "COP",
        statement_period: { start_date: "2026-11-01", end_date: "2026-11-30" },
        opening_balance: 1_000_000.0, closing_balance: 1_250_000.0,
        other_currencies: [ { currency: "USD", opening_balance: 300.0, closing_balance: 320.0 } ],
        transactions: [ purchase("2026-11-08", "EXITO POBLADO", -250_000.0, "COP"), purchase("2026-11-14", "AMAZON.COM", -20.0, "USD") ]
      }
    end

    def purchase(date, description, amount, currency)
      { date:, description:, amount:, currency:, reference: nil, category: nil }
    end

    def november(account) = AccountStatement::Coverage.new(account).months.find { _1.date == NOVEMBER }
end
