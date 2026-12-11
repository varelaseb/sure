require "application_system_test_case"

# On a phone, pressing Home's pace card opens the pace screen with the month's
# verdict and the category that spent the most visible without scrolling, and
# each row fits the screen's width with aligned columns
# (docs/specs/spending-pace.spec.html#acceptance-opens-budget, #acceptance-pace-screen-phone).
class PaceScreenPhoneTest < ApplicationSystemTestCase
  include EntriesTestHelper

  PHONE = [ 390, 844 ].freeze

  setup do
    user = users(:family_admin)
    budget = budgets(:one)
    [ [ "Entertainment and going out", 1_250, 1_000 ], [ "Groceries", 600, 120 ] ].each do |name, budgeted, spent|
      category = user.family.categories.create!(name: name, color: "#202020", lucide_icon: "circle")
      budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
      create_transaction(category: category, amount: spent, date: Date.current)
    end
    parent = user.family.categories.find_by!(name: "Entertainment and going out")
    sub = user.family.categories.create!(name: "Concerts", parent: parent, color: "#202020", lucide_icon: "circle")
    budget.budget_categories.create!(category: sub, budgeted_spending: 0, currency: "USD")
    create_transaction(category: sub, amount: 250, date: Date.current)

    sign_in user
    page.driver.browser.manage.window.resize_to(*PHONE)
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "pressing Home's pace card opens the pace screen with verdict and most-spent category above the fold" do
    visit root_path

    card_verdict = find("[data-testid=pace-card-open] [data-testid=pace-verdict]").text.strip
    find("[data-testid=pace-card-open]").click

    assert_current_path pace_path
    assert_selector "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]", text: card_verdict
    assert_selector "[data-testid=pace-screen-verdict] [data-testid=pace-mark]"
    assert_selector "[data-testid=pace-category-list] > ul > li:first-child [data-testid=pace-row-name]",
                    text: "Entertainment and going out"

    {
      "verdict" => "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]",
      "most spent row" => "[data-testid=pace-category-list] > ul > li:first-child"
    }.each do |what, selector|
      bottom = page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().bottom")
      assert_operator bottom, :<=, page.evaluate_script("window.innerHeight"), "#{what} is below the fold"
    end

    assert_operator page.evaluate_script("document.documentElement.scrollWidth"),
                    :<=,
                    page.evaluate_script("window.innerWidth"),
                    "page has horizontal overflow"

    overflowing = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("[data-testid=pace-category-list] li > a"))
        .filter((row) => row.getBoundingClientRect().right > window.innerWidth || row.scrollWidth > row.clientWidth).length
    JS
    assert_equal 0, overflowing, "a row runs past the screen's width"

    spent_edges = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("[data-testid=pace-category-list] [data-testid=pace-row-spent]"))
        .map((node) => Math.round(node.getBoundingClientRect().right))
    JS
    assert_operator spent_edges.size, :>=, 3, "expected parent and subcategory rows: #{spent_edges.inspect}"
    assert_equal 1, spent_edges.uniq.size, "spent column misaligned across rows: #{spent_edges.inspect}"
  end
end
