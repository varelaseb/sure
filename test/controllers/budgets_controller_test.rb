require "test_helper"

class BudgetsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    sign_in @user
    ensure_tailwind_build
  end

  test "index renders the current month budget directly with no redirect" do
    Budget.expects(:find_or_bootstrap).once.returns(budgets(:one))

    get budgets_url

    assert_response :success
    assert_includes response.body, budgets(:one).name
    assert_select "turbo-frame#budget_picker[loading=lazy][src=?]", picker_budgets_path(year: budgets(:one).start_date.year)
  end

  test "index queries oldest_entry_date at most once and picker queries it once" do
    oldest_entry_queries = []
    callback = lambda do |*, payload|
      next if payload[:cached]
      oldest_entry_queries << payload[:sql] if payload[:sql].include?('ORDER BY "entries"."date" ASC LIMIT')
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      get budgets_url
    end
    assert_response :success
    assert_operator oldest_entry_queries.size, :<=, 1, "expected at most 1 oldest_entry_date query on GET /budgets, got #{oldest_entry_queries.size}"

    oldest_entry_queries.clear
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      get picker_budgets_url(year: Date.current.year)
    end
    assert_response :success
    assert_operator oldest_entry_queries.size, :<=, 1, "expected at most 1 oldest_entry_date query on GET /budgets/picker, got #{oldest_entry_queries.size}"
    assert_select "turbo-frame#budget_picker"
  end

  test "show renders a specific month budget directly" do
    previous_month = Date.current.beginning_of_month - 1.month

    get budget_url(Budget.date_to_param(previous_month))

    assert_response :success
    assert_includes response.body, I18n.l(previous_month, format: :month_year)
  end

  test "show renders the budget page" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show says quietly by how much budgeted spending is over expected income" do
    budgets(:one).update!(budgeted_spending: 5_400, expected_income: 4_860)

    get budget_url(Budget.date_to_param(Date.current))

    assert_select "[data-testid=budget-income-line]", text: "$540 over expected income"
  end

  test "show has no income line while budgeted spending is within expected income" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "[data-testid=budget-income-line]", count: 0
  end

  test "show renders when the budget has spending but no expected income" do
    budgets(:one).update!(budgeted_spending: 4000, expected_income: nil)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show reconciles parent overage without marking shared children over budget" do
    budget = budgets(:one)
    parent_category = Category.create!(
      name: "Vehicle budget presentation",
      family: budget.family,
      color: "#4da568",
      lucide_icon: "car"
    )
    limited_category = Category.create!(
      name: "Vehicle payment presentation",
      parent: parent_category,
      family: budget.family
    )
    shared_category = Category.create!(
      name: "Vehicle fuel presentation",
      parent: parent_category,
      family: budget.family
    )
    parent_budget_category = BudgetCategory.create!(
      budget: budget,
      category: parent_category,
      budgeted_spending: 100,
      currency: "USD"
    )
    BudgetCategory.create!(
      budget: budget,
      category: limited_category,
      budgeted_spending: 80,
      currency: "USD"
    )
    shared_budget_category = BudgetCategory.create!(
      budget: budget,
      category: shared_category,
      budgeted_spending: 0,
      currency: "USD"
    )

    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: limited_category),
      date: Date.current,
      name: "Vehicle payment expense",
      amount: 1,
      currency: "USD"
    )
    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: parent_category),
      date: Date.current,
      name: "Vehicle parent expense",
      amount: 190.90,
      currency: "USD"
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget, parent_budget_category), text: /Over by:\s*\$91\.90/
    assert_select "a[href=?]", budget_budget_category_path(budget, shared_budget_category), count: 0
  end

  # The pill, the bar and the remaining figure all read near_limit?, so a line
  # filled by bills paid early stays green on every one of them.
  test "show keeps a line filled by bills out of the near-limit state" do
    budget_category = gym_line

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget_category.budget, budget_category) do
      assert_select "*", text: I18n.t("reports.budget_performance.status.good")
      assert_select ".bg-warning, .text-yellow-500", count: 0
    end
  end

  test "show marks a line near its limit by spending outside bills" do
    budget_category = gym_line
    create_transaction(category: budget_category.category, amount: 9, date: Date.current)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget_category.budget, budget_category) do
      assert_select "*", text: I18n.t("reports.budget_performance.status.warning")
      assert_select ".bg-warning", count: 1
      assert_select ".text-yellow-500", count: 1
    end
  end

  test "show displays ring-fenced child carry on the parent card" do
    budget = budgets(:one)
    parent_category = budget.family.categories.create!(name: "Parent rollover card", color: "#4da568")
    child_category = budget.family.categories.create!(name: "Child rollover card", parent: parent_category)
    previous_budget = budget.family.budgets.create!(
      start_date: 6.months.ago.beginning_of_month.to_date,
      end_date: 6.months.ago.end_of_month.to_date,
      budgeted_spending: 20,
      expected_income: 100,
      currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 20, currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: child_category, budgeted_spending: 20, currency: "USD", rollover_enabled: true
    )
    parent_budget_category = budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 100, currency: "USD"
    )
    budget.budget_categories.create!(
      category: child_category, budgeted_spending: 100, currency: "USD", rollover_enabled: true
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget, parent_budget_category),
                  text: /\+\$20\.00 rolled over/
  end

  test "breadcrumbs include the Plan hub for preview users" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", plan_path, minimum: 1
  end

  test "renders no Plan links without preview features" do
    budget_month_path = budget_path(Budget.date_to_param(Date.current))
    get budget_month_path

    assert_response :success
    assert_select "a[href=?]", plan_path, count: 0

    get desktop_chrome_path(path: budget_month_path)
    assert_response :success
    assert_select "a[href=?]", plan_path, count: 0
    assert_select "a[href=?]", budgets_path, minimum: 1
  end
  # --- Lot A3: cash on hand ---

  test "the cash panel is hidden without preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_no_match I18n.t("budgets.available_cash.heading"), response.body
  end

  test "the cash panel shows what goals have already claimed" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_match I18n.t("budgets.available_cash.heading"), response.body
    assert_match I18n.t("budgets.available_cash.free"), response.body
  end

  test "the free figure is the cash panel's one hero figure" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    start_date = Date.current.beginning_of_month
    budget = Budget.find_or_bootstrap(@user.family, start_date: start_date, user: @user)

    get budget_url(Budget.date_to_param(start_date))

    assert_response :success
    free_row = css_select("dt").find { |dt| dt.text.strip == I18n.t("budgets.available_cash.free") }.parent
    assert_select free_row, "dd.privacy-sensitive", text: /#{Regexp.escape(budget.free_cash_money.format)}/
    assert_select free_row.parent, "dd.text-2xl", count: 1
    assert_select free_row, "dd.text-2xl", count: 1
  end

  test "the cash panel lists bills due by month end, or before payday once one is declared" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @user.family.recurring_transactions.destroy_all
    start_date = Date.current.beginning_of_month
    declare_cash_series(name: "Power", amount: 120, due: Date.current - 1)

    get budget_url(Budget.date_to_param(start_date))

    assert_response :success
    assert_cash_row I18n.t("budgets.available_cash.due_by_month_end"), "−$120.00"
    assert_select "dt", text: I18n.t("budgets.available_cash.due_before_payday"), count: 0

    declare_cash_series(name: "Salary", amount: -4000, due: Date.current + 7)
    get budget_url(Budget.date_to_param(start_date))

    assert_cash_row I18n.t("budgets.available_cash.due_before_payday"), "−$120.00"
    assert_select "dt", text: I18n.t("budgets.available_cash.due_by_month_end"), count: 0
  end

  test "the cash panel shows no free figure while a bill's currency has no rate" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @user.family.recurring_transactions.destroy_all
    declare_cash_series(name: "Ferry", amount: 200, due: Date.current - 1, currency: "EUR")
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_cash_row I18n.t("budgets.available_cash.free"), ""
    assert_includes response.body, ERB::Util.html_escape(I18n.t("budgets.available_cash.bill_currency_warning", currencies: "EUR", currency: "USD"))
  end

  private
    # A one-off on the user's checking account; negative is income.
    def declare_cash_series(name:, amount:, due:, currency: "USD")
      series = @user.family.recurring_transactions.create!(
        name: name, account: accounts(:depository), amount: amount, currency: currency,
        bill_type: amount.negative? ? "income" : "bill", expected_day_of_month: due.day, anchor_date: due,
        last_occurrence_date: due, next_expected_date: due, status: "active", manual: true
      )
      RecurringTransaction::FrequencyPreset.apply(series, preset: "once", weekday: due.wday, once_on: due)
      series.save!
    end

    def assert_cash_row(label, value)
      row = css_select("dt").find { |dt| dt.text.strip == label }&.parent
      assert row, "no #{label} row"
      assert_equal value, css_select(row, "dd").first.text.strip
    end

    # A 100 line whose 90 bill was paid today: 90% spent, none of it outside bills.
    def gym_line
      budget = budgets(:one)
      category = budget.family.categories.create!(name: "Gym line presentation", color: "#4da568")
      pay_bill(create_bill(category: category, amount: 90, name: "Gym"), date: Date.current)
      budget.budget_categories.create!(category: category, budgeted_spending: 100, currency: "USD")
    end
end

class BudgetsControllerSharingTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:empty)
    @family.update!(personal_budgets: true)
    @owner = users(:josh)
    @viewer = users(:ann)
    @date = Date.current.beginning_of_month
  end

  test "household budget is viewable and editable by any family member" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner, household: true)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })
    assert_response :success

    patch budget_url(Budget.date_to_param(@date), params: { owner: "household" }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :redirect
  end

  test "household tab is unreachable once household_budget_enabled is off, falling back to the viewer's own budget" do
    @family.update!(household_budget_enabled: false)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })

    assert_response :success
    assert_equal @viewer.id, Budget.find_by(family: @family, start_date: @date).user_id
  end

  test "a member without a BudgetShare cannot view another member's personal budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })

    # Falls back to the viewer's own budget rather than the owner's.
    assert_response :success
    assert Budget.exists?(family: @family, start_date: @date, user_id: @viewer.id)
  end

  test "a read_only BudgetShare lets the viewer see but not edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_only")
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :success

    get edit_budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :not_found

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :not_found
  end

  test "a read_write BudgetShare lets the viewer edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_write")
    sign_in @viewer

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }

    assert_redirected_to budget_budget_categories_url(Budget.date_to_param(@date), owner: @owner.id)
    assert_equal 1000, Budget.find_by(family: @family, user: @owner).budgeted_spending.to_i
  end
end
