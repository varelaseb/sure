require "test_helper"
require "ostruct"

# docs/specs/currency-conversion.spec.html#formula
class ExchangeRate::SureRateTest < ActiveSupport::TestCase
  include ProviderTestHelper

  CAD_COP = BigDecimal("2456.64")
  COP_CAD = BigDecimal("0.00040706")

  setup do
    ExchangeRate.stubs(:provider).returns(nil)
  end

  test "every pair converts an owned amount at market divided by 1.1" do
    assert_equal CAD_COP / BigDecimal("1.1"), ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP")
    assert_equal COP_CAD / BigDecimal("1.1"), ExchangeRate.sure_rate(COP_CAD, from: "COP", to: "CAD")
    assert_equal BigDecimal("1.37") / BigDecimal("1.1"), ExchangeRate.sure_rate(BigDecimal("1.37"), from: "USD", to: "CAD")
    assert_equal 1, ExchangeRate.sure_rate(1, from: "CAD", to: "CAD")
    assert_nil ExchangeRate.sure_rate(nil, from: "CAD", to: "COP")
  end

  test "an owed amount converts at market divided by 0.9" do
    assert_in_delta 452.29, ExchangeRate.sure_rate(COP_CAD, from: "COP", to: "CAD", owed: true) * 1_000_000, 0.005
  end

  # docs/specs/currency-conversion.spec.html#where-transfer
  test "money paid into a debt converts at market times 0.9" do
    assert_equal CAD_COP * BigDecimal("0.9"), ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", debt_payment: true)
  end

  # docs/specs/currency-conversion.spec.html#where-once
  test "a leg into a currency other than the family's stays market" do
    assert_equal CAD_COP, ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", family_currency: "USD"), "into COP, then on into USD"
    assert_equal CAD_COP / BigDecimal("1.1"), ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", family_currency: "COP")
  end

  # docs/specs/currency-conversion.spec.html#where-stored-market
  test "rates_for and find_stored_rate read Sure's rate while the stored row stays market" do
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: Date.current, rate: CAD_COP)
    ExchangeRate.create!(from_currency: "USD", to_currency: "COP", date: Date.current, rate: 4100)

    rates = ExchangeRate.rates_for(%w[CAD USD], to: "COP")

    assert_in_delta 2233.3091, rates["CAD"], 0.0001
    assert_in_delta 4100 / 1.1, rates["USD"], 0.0001
    assert_in_delta 2729.6, ExchangeRate.rates_for(%w[CAD], to: "COP", owed: true)["CAD"], 0.0001
    assert_in_delta 2233.3091, ExchangeRate.find_stored_rate(from: "CAD", to: "COP").rate, 0.0001
    assert_equal CAD_COP, ExchangeRate.find_by!(from_currency: "CAD", to_currency: "COP").rate
  end

  test "find_or_fetch_rate stores the provider's market rate and returns Sure's" do
    provider = mock
    ExchangeRate.stubs(:provider).returns(provider)
    provider.expects(:fetch_exchange_rate).with(from: "COP", to: "CAD", date: Date.current).returns(
      provider_success_response(Provider::ExchangeRateConcept::Rate.new(date: Date.current, from: "COP", to: "CAD", rate: COP_CAD))
    )

    rate = ExchangeRate.find_or_fetch_rate(from: "COP", to: "CAD")

    assert_in_delta 370.05, (rate.rate * 1_000_000).round(2), 0.001
    assert_equal COP_CAD, ExchangeRate.find_by!(from_currency: "COP", to_currency: "CAD").rate
    assert_in_delta 452.29, (ExchangeRate.find_or_fetch_rate(from: "COP", to: "CAD", owed: true).rate * 1_000_000).round(2), 0.001
  end

  # docs/specs/currency-conversion.spec.html#where-given-rate
  test "Money#exchange_to converts at Sure's rate but keeps a typed rate" do
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: Date.current, rate: CAD_COP)

    assert_in_delta 2233.31, Money.new(1, "CAD").exchange_to("COP").amount, 0.005
    assert_in_delta 2729.60, Money.new(1, "CAD").exchange_to("COP", owed: true).amount, 0.005
    assert_equal 2400, Money.new(1, "CAD").exchange_to("COP", custom_rate: 2400).amount
  end

  test "the SQL lookups agree with the Ruby ones, owed carried per row" do
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: Date.current, rate: CAD_COP)

    sql = ->(from, owed) { ExchangeRate.connection.select_value("SELECT #{ExchangeRate.rate_sql(from: "'#{from}'", to: "'COP'", on: "CURRENT_DATE", owed: owed)}").to_d }
    entry_sql = ->(from) { ExchangeRate.connection.select_value("SELECT #{Portfolio::DailyReturns.entry_rate_lookup("'#{from}'", "CURRENT_DATE", to: "'COP'", family_currency: "'COP'")}").to_d }

    assert_in_delta ExchangeRate.rates_for([ "CAD" ], to: "COP")["CAD"], sql.call("CAD", false), 1e-9
    assert_in_delta ExchangeRate.rates_for([ "CAD" ], to: "COP", owed: true)["CAD"], sql.call("CAD", true), 1e-9
    assert_in_delta ExchangeRate.rates_for([ "CAD" ], to: "COP", owed: true)["CAD"], sql.call("CAD", "1 = 1"), 1e-9
    assert_in_delta ExchangeRate.rates_for([ "CAD" ], to: "COP")["CAD"], sql.call("CAD", "1 = 0"), 1e-9
    assert_in_delta ExchangeRate.rates_for([ "CAD" ], to: "COP")["CAD"], entry_sql.call("CAD"), 1e-9
    assert_equal 1, sql.call("COP", true)
  end

  test "stored_rates_on reads each pair and date at Sure's rate, within a lookback when given" do
    day = Date.current
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: day - 2, rate: CAD_COP)
    wanted = [ [ "CAD", "COP", day ], [ "CAD", "COP", day - 2 ] ]

    exact = ExchangeRate.stored_rates_on(wanted)
    assert_equal({ [ "CAD", "COP", day - 2 ] => CAD_COP / BigDecimal("1.1") }, exact)

    within = ExchangeRate.stored_rates_on(wanted, lookback: 5)
    assert_equal CAD_COP / BigDecimal("1.1"), within[[ "CAD", "COP", day ]]
    assert_equal CAD_COP, ExchangeRate.find_by!(from_currency: "CAD", to_currency: "COP").rate
  end

  # docs/specs/currency-conversion.spec.html#boundary-conversion-rate
  test "every lookup gives the market value when the caller asks for it" do
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: Date.current, rate: CAD_COP)

    assert_equal CAD_COP, ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", owed: true, value: :market)
    assert_equal CAD_COP, ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", debt_payment: true, value: "market")
    assert_equal CAD_COP, ExchangeRate.rates_for(%w[CAD], to: "COP", owed: true, value: :market)["CAD"]
    assert_equal CAD_COP, ExchangeRate.find_stored_rate(from: "CAD", to: "COP", value: :market).rate
    assert_equal CAD_COP, ExchangeRate.find_or_fetch_rate(from: "CAD", to: "COP", value: :market).rate
    assert_equal CAD_COP, ExchangeRate.stored_rates_on([ [ "CAD", "COP", Date.current ] ], value: :market).values.first
    assert_in_delta 2456.64, Money.new(1, "CAD").exchange_to("COP", owed: true, value: :market).amount, 0.005

    sql = ->(value) { ExchangeRate.connection.select_value("SELECT #{ExchangeRate.rate_sql(from: "'CAD'", to: "'COP'", on: "CURRENT_DATE", owed: "1 = 1", value: value)}").to_d }
    assert_in_delta CAD_COP, sql.call(:market), 1e-9
    assert_in_delta CAD_COP / BigDecimal("0.9"), sql.call(:conservative), 1e-9
    assert_equal "(fx.rate)", ExchangeRate.sure_rate_sql("fx.rate", from: "'CAD'", to: "'COP'", value: :market)
  end

  test "a value other than conservative or market is refused" do
    assert_raises(ArgumentError) { ExchangeRate.sure_rate(CAD_COP, from: "CAD", to: "COP", value: :optimistic) }
    assert_raises(ArgumentError) { ExchangeRate.sure_rate_sql("1", from: "'CAD'", to: "'COP'", value: nil) }
  end

  test "a disposal's proceeds convert at Sure's rate" do
    ExchangeRate.create!(from_currency: "CAD", to_currency: "COP", date: Date.current, rate: CAD_COP)
    trade = Trade.new(currency: "CAD")
    trade.stubs(:entry).returns(OpenStruct.new(date: Date.current, account: OpenStruct.new(family: OpenStruct.new(currency: "COP"))))

    assert_in_delta CAD_COP / BigDecimal("1.1"), trade.send(:exchange_rate_on_entry_date, "CAD", "COP", :conservative), 1e-9
  end
end
