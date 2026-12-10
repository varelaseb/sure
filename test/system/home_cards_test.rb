require "application_system_test_case"

# Home's cards on a desktop and on a phone (docs/specs/home.spec.html#desktop-layout).
class HomeCardsTest < ApplicationSystemTestCase
  CARDS = %w[pace-card home-review home-goal].freeze

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => true))
    family = @user.family
    family.budgets.find_or_create_by!(start_date: Date.current.beginning_of_month, end_date: Date.current.end_of_month) do |budget|
      budget.assign_attributes(budgeted_spending: 3_100, expected_income: 5_000, currency: "USD")
    end
    sign_in @user
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "on a desktop Home shows its cards in two columns, the pace card first, beside the sidebar" do
    page.driver.browser.manage.window.resize_to(1440, 900)
    visit root_path

    pace, review, goal = CARDS.map { |id| box(id) }
    sidebar = page.evaluate_script(%(document.querySelector("[data-app-layout-target='leftSidebar']").getBoundingClientRect().toJSON()))

    assert_operator sidebar["width"], :>, 0, "the sidebar is hidden"
    assert_operator sidebar["right"], :<=, pace["left"]
    assert_operator pace["right"], :<=, review["left"], "the cards are in one column"
    assert_in_delta pace["top"], review["top"], 1, "the pace card does not lead"
    assert_in_delta review["left"], goal["left"], 1
    assert_operator review["bottom"], :<=, goal["top"]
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
    def box(testid)
      assert_selector "[data-testid=#{testid}]"
      page.evaluate_script(%(document.querySelector("[data-testid=#{testid}]").getBoundingClientRect().toJSON()))
    end
end
