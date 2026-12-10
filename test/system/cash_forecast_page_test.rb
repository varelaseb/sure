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

  # acceptance-forecast-milestone
  test "the chart flags the month the first loan is paid off with its name, and keys it below on a phone" do
    sign_in forecast_family(:forecast_debt_goals).user
    paid_off = forecast_for(:forecast_debt_goals).milestones.all.sole
    visit cash_forecast_path

    assert_selector "#cash-forecast-chart line.flag", count: 1, visible: :all
    assert_selector "#cash-forecast-chart text.flag-label", text: "Car Loan", count: 1
    assert_no_selector "#cash-forecast-milestone-keys"
    month_index = forecast_for(:forecast_debt_goals).months.index { |month| month.starts_on == paid_off.finished_in }
    assert_equal "var(--color-success)", find("#cash-forecast-chart g.month[data-month-index='#{month_index}'] rect.bar")[:fill]

    # A name wider than a phone's chart goes in the keys below it.
    long_name = "Car Loan from Banco de Bogota over sixty months"
    paid_off.goal.update_columns(name: long_name)
    page.driver.browser.manage.window.resize_to(*PHONE)
    visit cash_forecast_path

    assert_selector "#cash-forecast-chart line.flag", count: 1, visible: :all
    assert_no_selector "#cash-forecast-chart text.flag-label"
    assert_selector "#cash-forecast-milestone-keys li", text: "#{I18n.l(paid_off.finished_in, format: "%b")} · #{long_name}"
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
