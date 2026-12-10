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

  test "the categories behind pace list the most money behind first, each with its bar and mark" do
    with_lines("Dining out" => 620, "Shopping" => 310, "Groceries" => 310) do
      spend("Dining out", 2 => 140, 9 => 140, 16 => 240)
      spend("Shopping", 16 => 100)
      spend("Groceries", 16 => 50)
      get pace_path

      assert_equal [ "Dining out", "Shopping" ], behind_names
      assert_select "[data-testid=pace-behind-row]", count: 2 do |rows|
        assert_select rows.first, "[data-testid=pace-behind-amount]", text: "$100 behind"
        assert_select rows.first, "[data-testid=pace-behind-line]", text: "Slow down · 1 week behind · $47/week left"
        assert_select rows.last, "[data-testid=pace-behind-amount]", text: "$30 behind"
        assert_select rows.last, "[data-testid=pace-behind-line]", text: /\AEase off · /
        rows.each { |row| assert_select row, "[data-testid=pace-mark]" }
      end
    end
  end

  test "a category spent past its budget after bills reads Over budget with how much over" do
    with_lines("Shopping" => 310) do
      spend("Shopping", 16 => 400)
      get pace_path

      assert_select "[data-testid=pace-behind-amount]", text: "$90 over"
      assert_select "[data-testid=pace-behind-line]", text: "Over budget until Mar 31"
      assert_select "[data-testid=pace-behind-amount].text-destructive"
    end
  end

  test "the categories on pace fold under one row naming how many and what they have left this week" do
    with_lines("Shopping" => 310, "Groceries" => 310, "Transport" => 310, "Fun" => 310) do
      spend("Shopping", 16 => 100)
      spend("Groceries", 16 => 50)
      get pace_path

      assert_select "details[data-testid=pace-on-pace-row]:not([open])" do
        assert_select "summary", text: /On pace · 3.*\$160 left this week/m
        assert_select "dt", count: 3
        assert_select "div", text: /Groceries\s*\$20 left/
        assert_select "div", text: /Transport\s*\$70 left/
      end
    end
  end

  test "a budget its subcategories share shows under it each that spent this week" do
    with_lines("Food" => 310) do
      dinners = @family.categories.create!(name: "Dinners out", parent: category("Food"), color: "#101010", lucide_icon: "utensils")
      @budget.budget_categories.create!(category: dinners, budgeted_spending: 0, currency: "USD")
      create_transaction(category: dinners, amount: 120, date: TODAY.change(day: 16))
      spend("Food", 9 => 40)
      get pace_path

      assert_equal [ "Food" ], behind_names
      assert_select "[data-testid=pace-behind-row] [data-testid=pace-subcategories]", text: /Dinners out\s*\$120 this week/
    end
  end

  test "pressing a category's row opens it in the month's budget" do
    with_lines("Shopping" => 310) do
      spend("Shopping", 16 => 100)
      get pace_path
      href = css_select("a[data-testid=pace-behind-row]").first["href"]
      line = @budget.budget_categories.find_by!(category: category("Shopping"))
      assert_equal budget_path(@budget, anchor: ActionView::RecordIdentifier.dom_id(line)), href

      get href
      assert_response :ok
      assert_select "##{ActionView::RecordIdentifier.dom_id(line)}"
    end
  end

  test "with no category behind, the screen says so and the On pace row shows its categories open" do
    with_lines("Groceries" => 310, "Transport" => 310) do
      spend("Groceries", 16 => 50)
      get pace_path

      assert_select "[data-testid=pace-behind-list]", count: 0
      assert_select "[data-testid=pace-none-behind]", text: "No category is behind pace"
      assert_select "details[data-testid=pace-on-pace-row][open] dt", count: 2
    end
  end

  test "spending in a category with no budget, and uncategorized, is one No budget row" do
    with_lines("Groceries" => 310) do
      gifts = @family.categories.create!(name: "Gifts", color: "#303030", lucide_icon: "gift")
      @budget.budget_categories.create!(category: gifts, budgeted_spending: 0, currency: "USD")
      create_transaction(category: gifts, amount: 85, date: TODAY.change(day: 4))
      create_transaction(amount: 40, date: TODAY.change(day: 10))
      get pace_path

      assert_select "details[data-testid=pace-no-budget-row]" do
        assert_select "summary", text: /No budget.*\$125 spent/m
        assert_select "div", text: /Gifts\s*\$85/
        assert_select "dt", count: 2
      end
    end
  end

  test "with no spending outside budgets, there is no No budget row" do
    with_lines("Groceries" => 310) do
      spend("Groceries", 16 => 50)
      get pace_path

      assert_select "[data-testid=pace-no-budget-row]", count: 0
    end
  end

  test "a category whose rent bill takes its whole budget has no row" do
    with_lines("Rent" => 1_500, "Shopping" => 310) do
      pay_bill(create_bill(category: category("Rent"), amount: 1_500, name: "Rent"), date: TODAY.change(day: 1))
      spend("Shopping", 16 => 100)
      get pace_path

      assert_equal [ "Shopping" ], behind_names
      assert_select "details[data-testid=pace-on-pace-row]", count: 0
      assert_no_match(/Rent/, css_select("main").text)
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

  test "the budget-first direction leads the budget page with the categories behind pace" do
    with_lines("Shopping" => 310) do
      spend("Shopping", 16 => 100)
      get budget_first_pace_path

      assert_response :ok
      assert_select "[data-testid=pace-behind-list] [data-testid=pace-behind-name]", text: "Shopping"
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

    def behind_names
      css_select("[data-testid=pace-behind-list] [data-testid=pace-behind-name]").map { |node| node.text.strip }
    end
end
