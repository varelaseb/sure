require "application_system_test_case"

# Home's cards on a desktop and on a phone (docs/specs/home.spec.html#desktop-layout).
class HomeCardsTest < ApplicationSystemTestCase
  CARDS = %w[pace-card home-review home-goal home-income].freeze
  CARD_GAP = 16 # xl:gap-4

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => true))
    family = @user.family
    family.budgets.find_or_create_by!(start_date: Date.current.beginning_of_month, end_date: Date.current.end_of_month) do |budget|
      budget.assign_attributes(budgeted_spending: 3_100, expected_income: 5_000, currency: "USD")
    end
    payday = Date.current + 7
    family.recurring_transactions.create!(
      name: "Payroll", account: accounts(:depository), amount: -2_430, currency: "USD", bill_type: "income",
      expected_day_of_month: payday.day, anchor_date: payday, last_occurrence_date: payday, next_expected_date: payday,
      status: "active", manual: true
    )
    sign_in @user
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "on a desktop Home shows its cards in two columns, the pace card first, beside the sidebar" do
    page.driver.browser.manage.window.resize_to(1440, 900)
    visit root_path
    assert_selector "[data-app-layout-target='leftSidebar']"

    pace, review, goal = CARDS.map { |id| box(id) }
    sidebar = page.evaluate_script(%(document.querySelector("[data-app-layout-target='leftSidebar']").getBoundingClientRect().toJSON()))

    assert_operator sidebar["width"], :>, 0, "the sidebar is hidden"
    assert_operator sidebar["right"], :<=, pace["left"]
    assert_operator pace["right"], :<=, review["left"], "the cards are in one column"
    assert_in_delta pace["top"], review["top"], 1, "the pace card does not lead"
    assert_in_delta review["left"], goal["left"], 1
    assert_operator review["bottom"], :<=, goal["top"]

    assert_income_under_pace
  end

  # The columns stack apart, so a taller right column leaves no gap under the pace card.
  test "on a desktop with no goal the next income sits right under the pace card" do
    @user.family.goals.destroy_all
    page.driver.browser.manage.window.resize_to(1440, 900)
    visit root_path

    pace, review, no_goal = %w[pace-card home-review home-no-goal].map { |id| box(id) }
    assert_operator pace["right"], :<=, review["left"], "the cards are in one column"
    assert_in_delta review["left"], no_goal["left"], 1
    assert_operator review["bottom"], :<=, no_goal["top"]
    assert_income_under_pace
  end

  test "on a phone Home shows its cards in one column, the pace card first" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    boxes = CARDS.map { |id| box(id) }
    boxes.each_cons(2) do |above, below|
      assert_in_delta above["left"], below["left"], 1
      assert_operator above["bottom"], :<=, below["top"]
    end
  end

  private
    def assert_income_under_pace
      pace, income = box("pace-card"), box("home-income")
      assert_in_delta pace["left"], income["left"], 1, "the next income is not in the pace card's column"
      assert_in_delta pace["bottom"] + CARD_GAP, income["top"], 1, "the next income is not right under the pace card"
    end

    def box(testid)
      assert_selector "[data-testid=#{testid}]"
      page.evaluate_script(%(document.querySelector("[data-testid=#{testid}]").getBoundingClientRect().toJSON()))
    end
end
