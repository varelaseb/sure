require "application_system_test_case"

# On a phone, pressing Home's pace card opens the pace screen with the month's
# verdict and the category that spent the most visible without scrolling, and
# each row fits the screen's width with aligned columns
# (docs/specs/spending-pace.spec.html#acceptance-opens-budget, #acceptance-pace-screen-phone).
class PaceScreenPhoneTest < ApplicationSystemTestCase
  include EntriesTestHelper

  PHONE = [ 390, 844 ].freeze
  DESKTOP = [ 1440, 900 ].freeze

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @budget = budgets(:one)
    sign_in @user
    page.driver.browser.manage.window.resize_to(*PHONE)
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "pressing Home's pace card opens the pace screen with verdict and most-spent category above the fold" do
    seed_budget(
      currency: "USD",
      lines: [ [ "Entertainment and going out", 1_250, 1_000 ], [ "Groceries", 600, 120 ] ],
      subcategory: [ "Entertainment and going out", "Concerts", 250 ]
    )

    visit root_path

    card_verdict = find("[data-testid=pace-card-open] [data-testid=pace-verdict]").text.strip
    find("[data-testid=pace-card-open]").click

    assert_current_path pace_path
    assert_selector "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]", text: card_verdict
    assert_selector "[data-testid=pace-screen-verdict] [data-testid=pace-mark]"
    assert_selector "[data-testid=pace-category-list] > ul > li:first-child [data-testid=pace-row-name]",
                    text: "Entertainment and going out"

    assert_above_the_fold
    assert_pace_layout(expected_rows: 3, expected_budgeted: 2)
  end

  test "wide currency figures fit without overlapping the progress bar on phone and desktop" do
    seed_budget(
      currency: "COP",
      lines: [ [ "Entertainment and going out", 2_500_000, 1_400_000 ], [ "Groceries", 900_000, 620_000 ] ],
      subcategory: [ "Entertainment and going out", "Concerts", 450_000 ],
      unbudgeted: [ "Gifts", 180_000 ]
    )

    visit pace_path

    assert_selector "[data-testid=pace-category-list] > ul > li:first-child [data-testid=pace-row-spent]",
                    text: Money.new(1_850_000, "COP").format(precision: 0)
    assert_selector "[data-testid=pace-category-list] > ul > li:first-child [data-testid=pace-row-budget]",
                    text: Money.new(2_500_000, "COP").format(precision: 0)

    assert_above_the_fold
    assert_pace_layout(expected_rows: 4, expected_budgeted: 2)

    page.driver.browser.manage.window.resize_to(*DESKTOP)
    assert_pace_layout(expected_rows: 4, expected_budgeted: 2)
  end

  private
    def seed_budget(currency:, lines:, subcategory:, unbudgeted: nil)
      account = if currency == "USD"
        accounts(:depository)
      else
        @family.update!(currency: currency)
        @budget.update!(currency: currency, budgeted_spending: lines.sum(&:second), expected_income: lines.sum(&:second) * 2)
        @family.accounts.create!(name: "Local #{currency}", currency: currency, balance: 0, accountable: Depository.new)
      end

      lines.each do |name, budgeted, spent|
        category = @family.categories.create!(name: name, color: "#202020", lucide_icon: "circle")
        @budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: currency)
        create_transaction(account: account, category: category, amount: spent, currency: currency, date: Date.current)
      end

      parent_name, sub_name, sub_spent = subcategory
      parent = @family.categories.find_by!(name: parent_name)
      sub = @family.categories.create!(name: sub_name, parent: parent, color: "#202020", lucide_icon: "circle")
      @budget.budget_categories.create!(category: sub, budgeted_spending: 0, currency: currency)
      create_transaction(account: account, category: sub, amount: sub_spent, currency: currency, date: Date.current)

      if unbudgeted
        name, spent = unbudgeted
        extra = @family.categories.create!(name: name, color: "#202020", lucide_icon: "circle")
        @budget.budget_categories.create!(category: extra, budgeted_spending: 0, currency: currency)
        create_transaction(account: account, category: extra, amount: spent, currency: currency, date: Date.current)
      end
    end

    def assert_above_the_fold
      {
        "verdict" => "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]",
        "most spent row" => "[data-testid=pace-category-list] > ul > li:first-child"
      }.each do |what, selector|
        bottom = page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().bottom")
        assert_operator bottom, :<=, page.evaluate_script("window.innerHeight"), "#{what} is below the fold"
      end
    end

    def assert_pace_layout(expected_rows:, expected_budgeted:)
      assert_operator page.evaluate_script("document.documentElement.scrollWidth"),
                      :<=,
                      page.evaluate_script("window.innerWidth"),
                      "page has horizontal overflow"

      metrics = page.evaluate_script(<<~JS)
        (() => {
          const card = document.querySelector("[data-testid=pace-category-list]");
          const cardRect = card.getBoundingClientRect();
          const headerSpans = card.querySelectorAll(":scope > div > span");
          const rows = Array.from(card.querySelectorAll("li > a")).map((row) => {
            const rowRect = row.getBoundingClientRect();
            const spent = row.querySelector("[data-testid=pace-row-spent]");
            const bar = row.querySelector("[data-testid=pace-row-bar]");
            const budget = row.querySelector("[data-testid=pace-row-budget]");
            const spentRect = spent.getBoundingClientRect();
            const budgetRect = budget.getBoundingClientRect();
            const barRect = bar ? bar.getBoundingClientRect() : null;
            return {
              rowOverflowsCard: rowRect.right > cardRect.right + 0.5 || row.scrollWidth > row.clientWidth,
              spentOverflows: spent.scrollWidth > spent.clientWidth,
              budgetOverflows: budget.scrollWidth > budget.clientWidth,
              spentRight: Math.round(spentRect.right),
              barLeft: barRect ? Math.round(barRect.left) : null,
              barRight: barRect ? Math.round(barRect.right) : null,
              barWidth: barRect ? Math.round(barRect.width) : null,
              budgetLeft: Math.round(budgetRect.left),
              budgetRight: Math.round(budgetRect.right),
              hasBudget: budget.textContent.trim().length > 0,
              hasBar: Boolean(barRect),
              budgetPastCard: budgetRect.right > cardRect.right + 0.5
            };
          });
          return {
            headerSpentRight: Math.round(headerSpans[1].getBoundingClientRect().right),
            headerBudgetRight: Math.round(headerSpans[3].getBoundingClientRect().right),
            rows
          };
        })()
      JS

      rows = metrics.fetch("rows")
      assert_operator rows.size, :>=, expected_rows, "expected at least #{expected_rows} rows: #{rows.inspect}"

      rows.each do |row|
        refute row["rowOverflowsCard"], "row overflows card: #{row.inspect}"
        refute row["spentOverflows"], "spent overflows its span: #{row.inspect}"
        refute row["budgetOverflows"], "budget overflows its span: #{row.inspect}"
        refute row["budgetPastCard"], "budget runs past card edge: #{row.inspect}"

        if row["hasBar"]
          assert_operator row["spentRight"], :<=, row["barLeft"], "spent overlaps progress bar: #{row.inspect}"
          assert_operator row["barRight"], :<=, row["budgetLeft"], "progress bar overlaps budget: #{row.inspect}"
          assert_operator row["barWidth"], :>=, 32, "progress bar too narrow: #{row.inspect}"
        end
      end

      spent_edges = [ metrics["headerSpentRight"], *rows.map { |row| row["spentRight"] } ]
      assert_equal 1, spent_edges.uniq.size, "spent column misaligned across header and rows: #{spent_edges.inspect}"

      budgeted_rows = rows.select { |row| row["hasBudget"] }
      assert_operator budgeted_rows.size, :>=, expected_budgeted, "expected budgeted rows: #{rows.inspect}"
      budget_edges = [ metrics["headerBudgetRight"], *budgeted_rows.map { |row| row["budgetRight"] } ]
      assert_equal 1, budget_edges.uniq.size, "budget column misaligned across header and rows: #{budget_edges.inspect}"
    end
end
