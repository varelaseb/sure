require "test_helper"

class CashForecastsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
  end

  # acceptance-twelve-months
  test "Forecast in the navigation opens twelve months of money in, money out, and cash at month end" do
    sign_in users(:forecast)

    get root_path
    assert_select "a#cash-forecast-nav[href=?]", cash_forecast_path, text: /Forecast/

    get cash_forecast_path
    assert_response :success
    assert_select "#cash-forecast-summary", text: /\$5,000\.00/
    assert_select "#cash-forecast-months tbody tr", count: 12
    12.times do |index|
      assert_select "#cash-forecast-months tbody tr", text: /#{I18n.l(Date.current.beginning_of_month.advance(months: index), format: "%B %Y")}/
    end
    assert_select "#cash-forecast-months thead", text: /Money in.*Money out.*Cash at month end/m
    assert_select "#cash-forecast-chart[data-controller='cash-forecast-chart']"
  end

  # acceptance-short
  test "marks each short month and no month out of credit when the card covers them" do
    sign_in users(:forecast_short)
    short_months = CashForecast.new(families(:forecast_short), user: users(:forecast_short)).months.count(&:short?)

    get cash_forecast_path

    assert_select "#cash-forecast-months tbody tr", text: /Short/, count: short_months
    assert_select "#cash-forecast-months tbody tr", text: /Out of credit/, count: 0
  end

  # acceptance-out-of-credit
  test "marks the months the card cannot cover out of credit" do
    sign_in users(:forecast_out_of_credit)
    months = CashForecast.new(families(:forecast_out_of_credit), user: users(:forecast_out_of_credit)).months

    get cash_forecast_path

    assert_select "#cash-forecast-months tbody tr", text: /Short/, count: months.count(&:short?)
    assert_select "#cash-forecast-months tbody tr", text: /Out of credit/, count: months.count(&:out_of_credit?)
    assert_select "#cash-forecast-summary", text: /Out of credit in #{I18n.l(months.find(&:out_of_credit?).starts_on, format: "%B")}/
  end

  # acceptance-no-cash
  test "without a checking or savings account the page offers to add one" do
    sign_in users(:forecast_no_cash)

    get cash_forecast_path

    assert_response :success
    assert_select "body", text: /The forecast needs a checking or savings account/
    assert_select "a[href=?]", new_depository_path, text: /Add account/
    assert_select "#cash-forecast-months", count: 0
  end

  test "shows the signed-in family's forecast only" do
    sign_in users(:forecast_not_cash)

    get cash_forecast_path

    assert_select "#cash-forecast-summary", text: /\$2,500\.00/
    assert_select "#cash-forecast-summary", text: /\$5,000\.00/, count: 0
  end
end
