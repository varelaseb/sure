require "application_system_test_case"
require Rails.root.join("test/support/cash_forecast_families").to_s

class CashForecastPageTest < ApplicationSystemTestCase
  include CashForecastFamilies

  PHONE = [ 375, 812 ].freeze

  # acceptance-collapse
  test "collapsing the list of months hides its rows and keeps the chart" do
    sign_in forecast_family(:forecast).user
    visit cash_forecast_path

    assert_selector "#cash-forecast-months tbody tr", count: 12
    find("#cash-forecast-months-toggle").click

    assert_no_selector "#cash-forecast-months tbody tr"
    assert_selector "#cash-forecast-chart svg"
    assert_selector "#cash-forecast-chart rect.bar", count: 12

    # It opens expanded on every visit.
    visit cash_forecast_path
    assert_selector "#cash-forecast-months tbody tr", count: 12
  end

  # acceptance-phone
  test "every month's cash at month end reads on a phone without scrolling sideways" do
    sign_in forecast_family(:forecast).user
    page.driver.browser.manage.window.resize_to(*PHONE)
    visit cash_forecast_path

    months = forecast_for(:forecast).months
    rows = all("#cash-forecast-months tbody tr", count: 12)
    rows.zip(months).each do |row, month|
      assert row.has_text?(ApplicationController.helpers.format_money(month.cash_at_end)), month.starts_on
    end

    overflow = page.evaluate_script(<<~JS)
      (() => {
        const main = document.getElementById("main");
        const cells = [...document.querySelectorAll("#cash-forecast-months tbody tr > :last-child")];
        return {
          main: main.scrollWidth - main.clientWidth,
          page: document.documentElement.scrollWidth - window.innerWidth,
          cells: cells.filter((cell) => cell.getBoundingClientRect().right > window.innerWidth).length
        };
      })()
    JS
    assert_equal({ "main" => 0, "page" => 0, "cells" => 0 }, overflow)
  end
end
