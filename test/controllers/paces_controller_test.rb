require "test_helper"

# The pace screen (docs/specs/spending-pace.spec.html#behind). March 2027
# starts on a Monday and has 31 days, clear of every fixture entry: a line's
# 310 budget gives a week's share of 70, weeks Mar 1-7, 8-14 and 15-21 by
# the 17th.
class PacesControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  TODAY = Date.new(2027, 3, 17)

  setup do
    @user = users(:family_admin)
    @family = @user.family
    ensure_tailwind_build
  end

  test "the screen leads with the month's verdict and its bar, as the card shows them" do
    with_lines("Groceries" => 310) do
      spend("Groceries", 16 => 50)
      get pace_path

      assert_response :ok
      assert_select "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]", text: "On pace"
      assert_select "[data-testid=pace-screen-verdict] [data-testid=pace-line]", text: /\A\$20 left this week/
      assert_select "[data-testid=pace-screen-verdict] [data-testid=pace-mark]"
    end
  end

  test "every category lists the most spent first, each with what it spent, its budget, and a bar in its own verdict's color" do
    with_lines("Dining out" => 620, "Shopping" => 310, "Groceries" => 310, "Transportation" => 310) do
      spend("Dining out", 2 => 140, 9 => 140, 16 => 240)
      spend("Shopping", 16 => 100)
      spend("Groceries", 16 => 50)
      get pace_path

      assert_equal [ "Dining out", "Shopping", "Groceries", "Transportation" ], row_names
      assert_equal [ "$520", "$100", "$50", "$0" ], row_texts("pace-row-spent")
      assert_equal [ "$620", "$310", "$310", "$310" ], row_texts("pace-row-budget")
      assert_equal %w[slow_down ease_off on_pace on_pace], bar_verdicts
      assert_select "[data-testid=pace-row-bar] .bg-destructive", count: 1
      assert_select "[data-testid=pace-row-bar] .bg-warning", count: 1
      assert_select "[data-testid=pace-row-bar] .bg-success", count: 2
    end
  end

  test "a category spent past its budget has a red bar" do
    with_lines("Shopping" => 310) do
      spend("Shopping", 16 => 400)
      get pace_path

      assert_equal %w[over_budget], bar_verdicts
      assert_select "[data-testid=pace-row-bar] .bg-destructive"
    end
  end

  test "subcategories show under their parent, the most spent first, one sharing its budget with no bar of its own" do
    with_lines("Food" => 310) do
      food = category("Food")
      [ [ "Coffee", 30 ], [ "Dinners out", 120 ] ].each do |name, amount|
        sub = @family.categories.create!(name: name, parent: food, color: "#101010", lucide_icon: "utensils")
        @budget.budget_categories.create!(category: sub, budgeted_spending: 0, currency: "USD")
        create_transaction(category: sub, amount: amount, date: TODAY.change(day: 16))
      end
      spend("Food", 9 => 40)
      get pace_path

      assert_equal [ "Food" ], row_names
      assert_select "[data-testid=pace-category-list] > ul > li [data-testid=pace-row-spent]", text: "$190"
      assert_equal %w[slow_down], bar_verdicts
      assert_select "[data-testid=pace-subcategories] > li[data-testid=pace-row]", count: 2 do |subs|
        assert_equal [ "Dinners out", "Coffee" ], subs.map { |sub| css_select(sub, "[data-testid=pace-row-name]").text.strip }
        assert_equal [ "$120", "$30" ], subs.map { |sub| css_select(sub, "[data-testid=pace-row-spent]").text.strip }
        subs.each { |sub| assert_select sub, "[data-testid=pace-row-bar]", count: 0 }
      end
    end
  end

  test "a category with no budget, and uncategorized, show what they spent among the rest, with no bar or budget" do
    with_lines("Groceries" => 310) do
      spend("Groceries", 16 => 50)
      gifts = @family.categories.create!(name: "Gifts", color: "#303030", lucide_icon: "gift")
      @budget.budget_categories.create!(category: gifts, budgeted_spending: 0, currency: "USD")
      create_transaction(category: gifts, amount: 85, date: TODAY.change(day: 4))
      create_transaction(amount: 40, date: TODAY.change(day: 10))
      get pace_path

      assert_equal [ "Gifts", "Groceries", "Uncategorized" ], row_names
      assert_select "[data-testid=pace-row-no-budget]", count: 2 do |rows|
        assert_equal [ "$85", "$40" ], rows.map { |row| css_select(row, "[data-testid=pace-row-spent]").text.strip }
        rows.each do |row|
          assert_select row, "[data-testid=pace-row-bar]", count: 0
          assert_equal "", css_select(row, "[data-testid=pace-row-budget]").text.strip
        end
      end
    end
  end

  test "a category with no budget that spent nothing has no row" do
    with_lines("Groceries" => 310) do
      gifts = @family.categories.create!(name: "Gifts", color: "#303030", lucide_icon: "gift")
      @budget.budget_categories.create!(category: gifts, budgeted_spending: 0, currency: "USD")
      get pace_path

      assert_equal [ "Groceries" ], row_names
    end
  end

  test "a category created after the budget with spending and no prior budget line shows with no bar and opens in the month's budget" do
    with_lines("Groceries" => 310) do
      spend("Groceries", 16 => 50)
      hobbies = @family.categories.create!(name: "Hobbies", color: "#303030", lucide_icon: "palette")
      create_transaction(category: hobbies, amount: 85, date: TODAY.change(day: 4))
      assert_nil @budget.budget_categories.find_by(category: hobbies)

      get pace_path

      assert_response :ok
      assert_equal [ "Hobbies", "Groceries" ], row_names
      assert_select "[data-testid=pace-row-no-budget]", count: 1 do |rows|
        row = rows.first
        assert_equal "Hobbies", css_select(row, "[data-testid=pace-row-name]").text.strip
        assert_equal "$85", css_select(row, "[data-testid=pace-row-spent]").text.strip
        assert_select row, "[data-testid=pace-row-bar]", count: 0
        assert_equal "", css_select(row, "[data-testid=pace-row-budget]").text.strip
      end

      line = @budget.budget_categories.find_by!(category: hobbies)
      href = css_select("[data-testid=pace-row-no-budget] > a").first["href"]
      assert_equal budget_path(@budget, anchor: ActionView::RecordIdentifier.dom_id(line)), href

      get href
      assert_response :ok
      assert_select "##{ActionView::RecordIdentifier.dom_id(line)}"
    end
  end

  test "a category's spending counts its bills, as the month's budget shows it" do
    with_lines("Rent" => 1_500, "Shopping" => 310) do
      pay_bill(create_bill(category: category("Rent"), amount: 1_500, name: "Rent"), date: TODAY.change(day: 1))
      spend("Shopping", 16 => 100)
      get pace_path

      assert_equal [ "Rent", "Shopping" ], row_names
      assert_equal [ "$1,500", "$100" ], row_texts("pace-row-spent")
      assert_equal [ "$1,500", "$310" ], row_texts("pace-row-budget")
    end
  end

  test "pressing a category's row opens it in the month's budget" do
    with_lines("Shopping" => 310) do
      spend("Shopping", 16 => 100)
      get pace_path
      href = css_select("[data-testid=pace-category-list] [data-testid=pace-row] a").first["href"]
      line = @budget.budget_categories.find_by!(category: category("Shopping"))
      assert_equal budget_path(@budget, anchor: ActionView::RecordIdentifier.dom_id(line)), href

      get href
      assert_response :ok
      assert_select "##{ActionView::RecordIdentifier.dom_id(line)}"
    end
  end

  test "the screen has one link to the month's budget" do
    with_lines("Groceries" => 310) do
      get pace_path

      assert_select "a[data-testid=pace-budget-link][href='#{budget_path(@budget)}']", count: 1
    end
  end

  test "with no budget to pace, the screen opens Budgets" do
    travel_to TODAY do
      sign_in @user
      get pace_path

      assert_redirected_to budgets_path
    end
  end

  test "default category names localize and tie-break by their displayed name" do
    with_lines("Groceries" => 310, "Shopping" => 310) do
      get pace_path(locale: :es)

      assert_response :ok
      assert_equal [ "Compras", "Supermercado" ], row_names
    end
  end

  private
    def with_lines(budgets_by_name)
      travel_to TODAY do
        @budget = @family.budgets.create!(start_date: TODAY.beginning_of_month, end_date: TODAY.end_of_month,
                                          budgeted_spending: budgets_by_name.values.sum, expected_income: 10_000, currency: "USD")
        budgets_by_name.each do |name, amount|
          created = @family.categories.create!(name: name, color: "#202020", lucide_icon: "circle")
          @budget.budget_categories.create!(category: created, budgeted_spending: amount, currency: "USD")
        end
        sign_in @user
        yield
      end
    end

    def category(name)
      @family.categories.find_by!(name: name)
    end

    def spend(name, amounts_by_day)
      amounts_by_day.each do |day, amount|
        create_transaction(category: category(name), amount: amount, date: TODAY.change(day: day))
      end
    end

    # The top-level rows' texts, in order.
    def row_texts(testid)
      css_select("[data-testid=pace-category-list] > ul > li > a [data-testid=#{testid}]").map { |node| node.text.strip }
    end

    def row_names
      row_texts("pace-row-name")
    end

    def bar_verdicts
      css_select("[data-testid=pace-category-list] > ul > li > a [data-testid=pace-row-bar]").map { |node| node["data-verdict"] }
    end
end
