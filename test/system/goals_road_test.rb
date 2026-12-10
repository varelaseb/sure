require "application_system_test_case"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# The Goals page in a browser: moving a goal up shows the new order at once,
# the debt strategy is picked from the page, and on a phone a debt goal's owed
# and progress read without scrolling sideways (goals spec #goals-page).
class GoalsRoadTest < ApplicationSystemTestCase
  include DebtGoalsTestHelper

  setup do
    @user = users(:empty)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  # acceptance-order
  test "moving the debt goal up makes it the top goal, and it stays" do
    create_savings_goal("Trip")
    create_debt_goal(create_loan(name: "Loan", owed: 10_000))

    visit goals_path
    assert_equal [ "Trip", "Loan" ], road_names

    within("#goals-road article[data-goal-name='Loan']") { click_on I18n.t("goals.goal_card.move_up") }
    assert_selector "#goals-road li:first-child article[data-goal-name='Loan']"

    visit goals_path
    assert_equal [ "Loan", "Trip" ], road_names
  end

  # acceptance-own-order
  test "picking My order lets the lower-rate debt goal move first" do
    create_debt_goal(create_loan(name: "High", owed: 1_000, rate: 30))
    create_debt_goal(create_loan(name: "Low", owed: 1_000, rate: 10))

    visit goals_path
    find("#goals-debt-strategy").click
    click_on I18n.t("goals.index.debt_strategy.my_order")
    assert_selector "#goals-debt-strategy", text: /#{I18n.t("goals.index.debt_strategy.my_order")}/i

    within("#goals-road article[data-goal-name='Low']") { click_on I18n.t("goals.goal_card.move_up") }
    assert_selector "#goals-road li:first-child article[data-goal-name='Low']"
  end

  # acceptance-phone-tab (the Goals page at phone width; the bar's tab is navigation's)
  test "on a phone a debt goal's owed and progress read without scrolling sideways" do
    loan = create_loan(name: "Loan - Prestamo Juanca", owed: 40_000_000, currency: "COP")
    create_debt_goal(loan, target: Date.current.advance(months: 4))
    loan.update!(balance: 23_400_000)
    page.current_window.resize_to(390, 844)

    visit goals_path

    within("#goals-road article[data-goal-name='Loan - Prestamo Juanca']") do
      assert_text Money.new(23_400_000, "COP").format(precision: 0)
      assert_selector "[role=progressbar][aria-valuenow='41']"
    end
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth"),
           "the Goals page scrolls sideways on a phone"
  end

  # acceptance-add-debt-goal
  test "adding a debt goal asks savings or debt, then only the debt and its month" do
    loan = create_loan(name: "Davivienda", owed: 40_000_000, currency: "COP")
    loan.update!(owner: @user)
    month = Date.current.next_month(4)

    visit goals_path
    click_on I18n.t("goals.empty_state.new_goal")
    within("dialog") do
      assert_no_selector "select[name='goal[debt_account_id]']", visible: true
      choose I18n.t("goals.new.kinds.debt.label")
      select "Davivienda", from: I18n.t("goals.debt_form.debt")
      find("input[name='goal[target_month]']").execute_script("this.value = arguments[0]", month.strftime("%Y-%m"))
      click_on I18n.t("goals.form.create")
    end

    within("#goals-road article[data-goal-name='Davivienda']") do
      assert_text Money.new(40_000_000, "COP").format(precision: 0)
      assert_text I18n.t("goals.goal_card.no_payment_plan", target: I18n.l(month, format: "%b %Y"))
    end
  end

  # acceptance-quarter
  test "a quarter is recorded once its card is on screen, and shown no more" do
    loan = create_loan(name: "Halfway", owed: 10_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 4_500)

    visit goals_path
    assert_selector "#goals-road article[data-goal-name='Halfway'][data-goal-card-motion-kind-value=quarter]"
    assert_selector "#goals-road article[data-goal-name='Halfway'] [data-goal-card-motion-target=mark]", visible: :all
    50.times { break if goal.reload.quarters_celebrated == 2; sleep 0.1 }
    assert_equal 2, goal.reload.quarters_celebrated

    visit goals_path
    assert_selector "#goals-road article[data-goal-name='Halfway']"
    assert_no_selector "#goals-road article[data-goal-card-motion-kind-value=quarter]"
  end

  private
    def road_names
      all("#goals-road article").map { |card| card["data-goal-name"] }
    end
end
