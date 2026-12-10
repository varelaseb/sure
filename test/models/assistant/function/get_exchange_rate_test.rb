require "test_helper"

class Assistant::Function::GetExchangeRateTest < ActiveSupport::TestCase
  setup do
    @function = Assistant::Function::GetExchangeRate.new(users(:family_admin))
  end

  test "reads the app's stored rate, at Sure's rate" do
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: Date.current, rate: market_rate_for(1.1))

    result = @function.call("from" => "eur", "to" => "USD")

    assert_equal [ "EUR", "USD", Date.current.iso8601 ], result.values_at(:from, :to, :date)
    assert_in_delta 1.1, result[:rate].to_d, 0.05
  end

  test "an unknown currency is refused" do
    assert @function.call("from" => "XXQ", "to" => "USD")[:error]
  end
end
