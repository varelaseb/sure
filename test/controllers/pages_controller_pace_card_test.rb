require "test_helper"

# The pace card on Home (docs/specs/spending-pace.spec.html#acceptance).
# March 2027 starts on a Monday and has 31 days, clear of every fixture
# entry: a 3,100 budget gives a week's share of 700, weeks Mar 1-7, 8-14 and
# 15-21 by the 17th.
class PagesControllerPaceCardTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  TODAY = Date.new(2027, 3, 17)

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @food = categories(:food_and_drink)
    ensure_tailwind_build
  end

  test "on pace, with what is left this week and per week to the month's end, its mark past the spending" do
    with_budget do
      spend(2 => 700, 9 => 700, 16 => 320)
      get root_path

      assert_verdict "On pace"
      assert_select "[data-testid=pace-line]", text: "$380 left this week · $644/week to Mar 31"
      assert_select "[data-testid=pace-line] strong", text: "$380"
      spent = css_percent("[data-testid=pace-card-open] .h-full")
      mark = css_percent("[data-testid=pace-mark]")
      assert_operator mark, :>, spent
    end
  end

  test "rent paid on the first leaves the card on pace" do
    with_budget(budgeted: 4_000) do
      pay_bill(create_bill(category: categories(:one), amount: 900, name: "Rent"), date: TODAY.change(day: 1))
      spend(2 => 700, 9 => 700, 16 => 320)
      get root_path

      assert_verdict "On pace"
    end
  end

  test "bills filling the whole budget leave an empty bar while nothing else is spent, a full one once over" do
    with_budget(budgeted: 900) do |budget|
      budget.budget_categories.create!(category: categories(:one), budgeted_spending: 900, currency: "USD")
      pay_bill(create_bill(category: categories(:one), amount: 900, name: "Rent"), date: TODAY.change(day: 1))
      get root_path

      assert_verdict "On pace"
      assert_equal 0, css_percent("[data-testid=pace-card-open] .h-full")
      assert_equal 0, css_percent("[data-testid=pace-mark]")

      spend(16 => 50)
      get root_path

      assert_verdict "Over budget"
      assert_equal 100, css_percent("[data-testid=pace-card-open] .h-full")
    end
  end

  test "bills past the whole budget leave a full bar and mark at zero with nothing else spent" do
    with_budget(budgeted: 500) do |budget|
      budget.budget_categories.create!(category: categories(:one), budgeted_spending: 900, currency: "USD")
      pay_bill(create_bill(category: categories(:one), amount: 900, name: "Rent"), date: TODAY.change(day: 1))
      get root_path

      assert_verdict "Over budget"
      assert_equal 100, css_percent("[data-testid=pace-card-open] .h-full")
      assert_equal 0, css_percent("[data-testid=pace-mark]")
    end
  end

  test "a quarter of a week's share behind eases off" do
    with_budget do
      spend(2 => 700, 9 => 700, 16 => 875)
      get root_path

      assert_verdict "Ease off"
      assert_select "[data-testid=pace-line]", text: "$175 behind · $385/week left"
      assert_select "[data-testid=pace-line] strong", text: "$175 behind"
    end
  end

  test "one and a half weeks' share behind slows down, 2 weeks behind" do
    with_budget(today: TODAY.change(day: 10)) do
      spend(2 => 700, 9 => 1_750)
      get root_path

      assert_verdict "Slow down"
      assert_select "[data-testid=pace-line]", text: "2 weeks behind · $207/week left"
    end
  end

  test "three weeks' share last week and nothing this week still slows down" do
    with_budget do
      spend(2 => 700, 9 => 2_100)
      get root_path

      assert_verdict "Slow down"
      assert_select "[data-testid=pace-line]", text: /1 week behind/
    end
  end

  test "an underspent last week leaves this week its share alone and names no surplus" do
    with_budget do
      spend(2 => 700, 9 => 300)
      get root_path

      assert_verdict "On pace"
      assert_select "[data-testid=pace-line]", text: /\A\$700 left this week · /
      assert_no_match(/surplus/i, css_select("[data-testid=pace-card]").text)
    end
  end

  test "spending past the budget after bills is over budget" do
    with_budget do
      spend(2 => 700, 9 => 700, 16 => 1_840)
      get root_path

      assert_verdict "Over budget"
      assert_select "[data-testid=pace-line]", text: "$140 over until Mar 31"
    end
  end

  test "amounts show in the family's currency, counting other currencies as Sure converts them" do
    @family.update!(currency: "CAD")
    pesos = @family.accounts.create!(name: "Bogota", currency: "COP", balance: 0, accountable: Depository.new)
    ExchangeRate.create!(from_currency: "COP", to_currency: "CAD", date: TODAY.change(day: 1), rate: 0.0003)

    with_budget(currency: "CAD") do
      create_transaction(category: @food, account: pesos, amount: 1_000_000, currency: "COP", date: TODAY.change(day: 16))
      get root_path

      spent = 1_000_000 * ExchangeRate.sure_rate(BigDecimal("0.0003"), from: "COP", to: "CAD")
      left = Money.new(700 - spent, "CAD").format(precision: 0)
      assert_select "[data-testid=pace-line]", text: /\A#{Regexp.escape(left)} left this week/
      assert_includes css_select("[data-testid=pace-card]").text, Money.new(spent, "CAD").format(precision: 0)
    end
  end

  test "pressing the card opens the pace screen" do
    with_budget do
      get root_path
      href = css_select("a[data-testid=pace-card-open]").first["href"]
      assert_equal pace_path, href

      get href
      assert_response :ok
      assert_select "[data-testid=pace-screen-verdict] [data-testid=pace-verdict]", text: "On pace"
    end
  end

  test "with no budget for the month, the card asks for one and shows no verdict" do
    travel_to TODAY do
      sign_in @user
      get root_path

      assert_select "[data-testid=pace-no-budget]", text: /No budget for March/
      assert_select "[data-testid=pace-no-budget] a[href='#{budgets_path}']", text: "Set a budget"
      assert_select "[data-testid=pace-verdict]", count: 0
    end
  end

  test "a budget with no budgeted spending asks for one too" do
    with_budget(budgeted: 0) do
      get root_path

      assert_select "[data-testid=pace-no-budget]"
    end
  end

  test "on pace with a budget over expected income, a quiet line names by how much and opens the budget" do
    with_budget(expected_income: 2_560) do |budget|
      spend(2 => 700)
      get root_path

      assert_verdict "On pace"
      assert_select "a[data-testid=pace-income-line][href='#{budget_path(budget)}']", text: "Budget $540 over income"
    end
  end

  test "a budget within expected income shows no income line" do
    with_budget do
      get root_path

      assert_select "[data-testid=pace-income-line]", count: 0
    end
  end

  test "on pace with cash forecast to run short, a line names the day" do
    with_budget do
      cash_runs_short_on(TODAY + 17)
      spend(2 => 700)
      get root_path

      assert_verdict "On pace"
      assert_select "[data-testid=pace-cash-line]", text: "Cash runs short Apr 3"
    end
  end

  test "pressing the cash line opens Cash forecast" do
    with_budget do
      cash_runs_short_on(TODAY + 17)
      get root_path
      href = css_select("a[data-testid=pace-cash-line]").first["href"]
      assert_equal cash_forecast_path, href

      get href
      assert_response :ok
      assert_includes response.body, I18n.t("cash_forecasts.show.title")
    end
  end

  test "the cash line names the day with no budget for the month too" do
    travel_to TODAY do
      cash_runs_short_on(TODAY + 17)
      sign_in @user
      get root_path

      assert_select "[data-testid=pace-no-budget]"
      assert_select "a[data-testid=pace-cash-line]", text: "Cash runs short Apr 3"
    end
  end

  test "with cash not forecast to run short, the card shows its verdict and no cash line" do
    with_budget do
      cash_stays_ample
      spend(2 => 700)
      get root_path

      assert_verdict "On pace"
      assert_select "[data-testid=pace-cash-line]", count: 0
    end
  end

  private
    def with_budget(budgeted: 3_100, expected_income: 5_000, currency: "USD", today: TODAY)
      travel_to today do
        budget = @family.budgets.create!(start_date: today.beginning_of_month, end_date: today.end_of_month,
                                         budgeted_spending: budgeted, expected_income: expected_income, currency: currency)
        sign_in @user
        yield budget
      end
    end

    def spend(amounts_by_day)
      amounts_by_day.each do |day, amount|
        create_transaction(category: @food, amount: amount, date: TODAY.change(day: day))
      end
    end

    # Only the shared checking account holds cash: 1,000, a 2,000 bill on
    # `day` and a 5,000 salary the day after, both next month so this month's
    # budget after bills is untouched. The cash warning's low is `day`.
    def cash_runs_short_on(day)
      only_checking_holds(1_000)
      schedule("Insurance", 2_000, day)
      schedule("Salary", -5_000, day + 1)
    end

    def cash_stays_ample
      only_checking_holds(100_000)
    end

    def only_checking_holds(balance)
      @family.recurring_transactions.destroy_all
      @family.accounts.where(accountable_type: "Depository").where.not(id: accounts(:depository).id).update_all(balance: 0)
      accounts(:depository).update_columns(balance: balance)
    end

    def schedule(name, amount, due_on)
      series = @family.recurring_transactions.create!(
        name: name, account: accounts(:depository), amount: amount, currency: "USD",
        expected_day_of_month: due_on.day, last_occurrence_date: due_on - 1.month,
        next_expected_date: due_on, status: "active", manual: true
      )
      series.recurring_occurrences.delete_all
      series.recurring_occurrences.create!(family: @family, original_due_on: due_on, due_on: due_on, currency: "USD")
    end

    def assert_verdict(word)
      assert_response :ok
      assert_select "[data-testid=pace-verdict]", text: word
    end

    def css_percent(selector)
      css_select(selector).first["style"][/[\d.]+(?=%)/].to_f
    end
end
