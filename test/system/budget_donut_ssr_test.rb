require "application_system_test_case"

# Verifies that Budgets renders its spending ring inline on first paint with
# working segment hover and zero D3 downloads, and that Home cold loads on a
# phone avoid downloading off-screen chart/admin scripts
# (navigation.spec.html #loading-speed-scripts, #acceptance-phone-lean).
class BudgetDonutSsrTest < ApplicationSystemTestCase
  PHONE = [ 390, 844 ].freeze

  setup do
    @user = users(:family_admin)
    sign_in @user
  end

  test "budgets paints inline SSR donut ring with hover and downloads no d3 modules" do
    page.driver.browser.manage.window.resize_to(*PHONE)
    budget = budgets(:one)
    category = categories(:food_and_drink)
    budget_category = budget.budget_categories.find_or_create_by!(category: category) do |bc|
      bc.budgeted_spending = 500
      bc.currency = budget.currency
    end
    budget_category.update!(budgeted_spending: 500)
    budget.update!(budgeted_spending: 1_000, expected_income: 5_000)

    accounts(:depository).entries.create!(
      name: "Donut hover coffee",
      date: budget.start_date + 1.day,
      amount: 120,
      currency: budget.currency,
      entryable: Transaction.create!(category: category)
    )

    visit budget_path(Budget.date_to_param(budget.start_date))

    assert_selector "[data-controller='donut-chart'] svg[data-ssr='true'] path.visible-path[data-segment-id='#{budget_category.id}']"

    # Wait for lazy-loaded donut-chart Stimulus controller to connect, then hover the SSR arc
    assert_selector "[data-controller='donut-chart']"
    Timeout.timeout(5) do
      sleep 0.05 until page.evaluate_script(<<~JS)
        Boolean(window.Stimulus?.getControllerForElementAndIdentifier(
          document.querySelector("[data-controller='donut-chart']"),
          "donut-chart"
        ))
      JS
    end

    page.execute_script(<<~JS, budget_category.id.to_s)
      const path = document.querySelector(`[data-controller='donut-chart'] path.visible-path[data-segment-id='${arguments[0]}']`);
      path.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    JS
    assert_selector "#segment_#{budget_category.id}", visible: true, wait: 5

    page.execute_script(<<~JS, budget_category.id.to_s)
      const group = document.querySelector(`[data-controller='donut-chart'] g.arc[data-segment-id='${arguments[0]}']`);
      group.dispatchEvent(new MouseEvent("mouseleave", { bubbles: false }));
    JS
    assert_selector "[data-donut-chart-target='defaultContent']", visible: true, wait: 5

    loaded_urls = page.evaluate_script("performance.getEntriesByType('resource').map((r) => r.name)")
    d3_scripts = loaded_urls.select { |url| url.include?("/assets/d3") }
    assert_empty d3_scripts, "expected no d3 scripts on Budgets, found: #{d3_scripts.inspect}"
    combobox_css = loaded_urls.select { |url| url.include?("hotwire_combobox") && url.end_with?(".css") }
    assert_empty combobox_css, "expected no hotwire_combobox.css on Budgets, found: #{combobox_css.inspect}"
  end

  test "home cold load on phone skips off-screen chart and admin scripts" do
    page.driver.browser.manage.window.resize_to(*PHONE)
    visit root_path
    assert_selector "h1", text: @user.first_name

    loaded_urls = page.evaluate_script("performance.getEntriesByType('resource').map((r) => r.name)")
    offscreen = loaded_urls.select do |url|
      url.include?("/assets/d3") ||
        url.include?("pickr") ||
        url.include?("donut_chart_controller") ||
        url.include?("ai_prompt_editor_controller")
    end
    assert_empty offscreen, "expected no off-screen chart/admin scripts on phone Home, found: #{offscreen.inspect}"
  end
end
