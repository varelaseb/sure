require "application_system_test_case"

# On a phone the pace screen's verdict and the category that spent the most
# show without scrolling, and each row fits the screen's width
# (docs/specs/spending-pace.spec.html#acceptance-pace-screen-phone).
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

  test "the verdict and the category that spent the most show without scrolling, each row within the screen" do
    visit pace_path

    assert_selector "[data-testid=pace-row]", text: "Entertainment and going out"
    {
      "verdict" => "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]",
      "most spent row" => "[data-testid=pace-category-list] [data-testid=pace-row]"
    }.each do |what, selector|
      bottom = page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().bottom")
      assert_operator bottom, :<=, page.evaluate_script("window.innerHeight"), "#{what} is below the fold"
    end

    overflowing = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("[data-testid=pace-category-list] li > a"))
        .filter((row) => row.getBoundingClientRect().right > window.innerWidth || row.scrollWidth > row.clientWidth).length
    JS
    assert_equal 0, overflowing, "a row runs past the screen's width"

    spent_edges = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("[data-testid=pace-category-list] [data-testid=pace-row-spent]"))
        .map((node) => Math.round(node.getBoundingClientRect().right))
    JS
    assert_equal 1, spent_edges.uniq.size, "spent column misaligned across rows: #{spent_edges.inspect}"
  end
end
