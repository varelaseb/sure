require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# A debt goal's page (goals spec #goals-debt-detail, #goals-extra).
class DebtGoalPageTest < ActionDispatch::IntegrationTest
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
    @user = users(:empty)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build

    @loan = create_loan(name: "Loan - Juanca", owed: 10_000, rate: 12, paid: "added", day: 25)
    @bill = pay_monthly(@loan, 2_000)
    @goal = create_debt_goal(@loan, target: Date.new(2027, 4, 1))
  end

  # acceptance-projection
  test "shows each month to the payoff with its payment, interest and owed at its end, the target month marked" do
    get goal_url(@goal)

    assert_response :success
    rows = css_select("table tbody tr")
    assert_equal %w[January February March April May June].map { |m| "#{m} 2027" },
                 rows.map { |row| row.at_css("th span").text.strip }
    january = rows.first.css("td").map { |cell| cell.text.squish }
    assert_equal [ "$2,000", "$100", "", "$8,100" ], january
    assert_match "Target", rows[3].at_css("th").text
    assert_match "Paid off", rows.last.at_css("th").text
    assert_equal "$0", rows.last.css("td").last.text.strip

    assert_select "[data-controller='debt-projection-chart']"
    assert_match "Behind", response.body
    assert_match "Paid off in June 2027, 2 months after April 2027", response.body
  end

  # acceptance-extra
  test "an extra amount a month shows the months sooner and the interest saved, and changes nothing" do
    what_if = @goal.payoff_with_extra(1_200)

    assert_no_changes -> { [ @goal.reload.attributes, @bill.reload.attributes, RecurringTransaction.count ] } do
      get goal_url(@goal, extra: 1_200)
    end

    assert_response :success
    assert_select "[data-testid='debt-extra-sooner']", text: /2 months sooner\s+April 2027/
    assert_select "[data-testid='debt-extra-interest']", text: /#{Regexp.escape(what_if.interest_saved.format(precision: 0))}/
  end

  test "a debt no bill pays says no payment plan reaches zero and offers to add a bill" do
    @bill.destroy!

    get goal_url(@goal)

    assert_response :success
    assert_match "No payment plan reaches zero", response.body
    assert_select "a[href='#{new_recurring_transaction_path}']", text: "Add a bill paying it"
  end

  test "a payment no rate converts is left out, and the page says the projection is incomplete" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    debt_family.recurring_transactions.create!(
      name: "Euro top-up", account: checking, destination_account: @loan, amount: 500, currency: "EUR",
      expected_day_of_month: 20, last_occurrence_date: Date.current, next_expected_date: Date.current,
      status: "active", manual: true
    )

    get goal_url(@goal)

    assert_response :success
    assert_select "p", text: /#{Regexp.escape(I18n.t("goals.currency_warning.debt.title"))}/
    assert_equal "$2,000", css_select("table tbody tr").first.css("td").first.text.strip
  end

  test "another debt goal's left-out payment flags only that goal, on its page and its card" do
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    eur_loan = create_loan(name: "Has EUR bill", owed: 5_000)
    pay_monthly(eur_loan, 500, currency: "EUR")
    has_eur = create_debt_goal(eur_loan, target: Date.new(2027, 4, 1))
    title = I18n.t("goals.currency_warning.debt.title")

    get goal_url(@goal)
    assert_response :success
    assert_select "p", text: /#{Regexp.escape(title)}/, count: 0
    assert_no_match "EUR payments", response.body

    get goal_url(has_eur)
    assert_select "p", text: /#{Regexp.escape(title)}/
    assert_match I18n.t("goals.currency_warning.debt.body.one", from: "EUR", to: "USD"), response.body

    get goals_url
    marker = I18n.t("goals.goal_card.partial_payments")
    assert_select "article[data-goal-name='#{@goal.name}']", text: /#{Regexp.escape(marker)}/, count: 0
    assert_select "article[data-goal-name='Has EUR bill']", text: /#{Regexp.escape(marker)}/
  end

  test "editing a goal whose target month passed keeps that month on offer" do
    @goal.update_columns(target_date: Date.new(2026, 11, 30))

    get edit_goal_url(@goal)

    assert_response :success
    assert_equal "2026-11", css_select("input[name='goal[target_month]']").sole["min"]
  end

  test "another family's debt goal is not found" do
    other = users(:family_admin)
    other.update!(preferences: (other.preferences || {}).merge("preview_features_enabled" => true))
    sign_in other

    get goal_url(@goal)

    assert_redirected_to goals_path
  end
end
