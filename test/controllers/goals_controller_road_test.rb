require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# The Goals page as the plan: active goals in the family's order, debt goals
# with owed, paid down and Paid off in, the debt-free month, reordering, the
# debt strategy, and quarter marks (goals spec #goals-page).
class GoalsControllerRoadTest < ActionDispatch::IntegrationTest
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
    @user = users(:empty)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
  end

  # acceptance-paid-down
  test "a debt goal whose balance fell shows owed, paid down, and progress" do
    loan = create_loan(name: "Prestamo", owed: 40_000_000, currency: "COP")
    create_debt_goal(loan, target: Date.new(2027, 5, 1))
    loan.update!(balance: 23_400_000)

    get goals_url

    assert_response :success
    within_card("Prestamo") do
      assert_select "span", text: Money.new(23_400_000, "COP").format(precision: 0)
      assert_select "strong", text: Money.new(16_600_000, "COP").format(precision: 0)
      assert_select "[role=progressbar][aria-valuenow='41']"
      assert_select "span", text: I18n.t("goals.goal_card.percent_of", percent: 41, amount: Money.new(40_000_000, "COP").format(precision: 0))
    end
  end

  # acceptance-grown
  test "a debt grown past where it started shows nothing paid down and no progress" do
    loan = create_loan(name: "Grown", owed: 10_000)
    create_debt_goal(loan)
    loan.update!(balance: 10_400)

    get goals_url

    within_card("Grown") do
      assert_select "strong", text: Money.new(0, "USD").format(precision: 0)
      assert_select "[role=progressbar][aria-valuenow='0']"
    end
  end

  # acceptance-on-track
  test "a debt paid off before its target shows On track, its month, and how many months ahead" do
    loan = create_loan(name: "Ahead", owed: 10_000, rate: 29.27, stated_as: "ea", paid: "monthly", day: 5)
    pay_monthly(loan, 2_500)
    create_debt_goal(loan, target: Date.new(2027, 6, 1))

    get goals_url

    within_card("Ahead") do
      assert_select "span", text: I18n.t("goals.status.on_track")
      assert_select "small", text: I18n.t("goals.goal_card.paid_off_in")
      assert_select "strong", text: "Apr 2027"
      assert_select "p", text: I18n.t("goals.goal_card.target_months_ahead", count: 2, target: "Jun 2027")
    end
  end

  # acceptance-behind
  test "a debt paid off after its target shows Behind, its month, and how many months after" do
    loan = create_loan(name: "Late", owed: 10_000)
    pay_monthly(loan, 2_500)
    create_debt_goal(loan, target: Date.new(2027, 2, 1))

    get goals_url

    within_card("Late") do
      assert_select "span", text: I18n.t("goals.status.behind")
      assert_select "strong.text-warning", text: "Apr 2027"
      assert_select "p", text: I18n.t("goals.goal_card.months_after_target", count: 2, target: "Feb 2027")
    end
  end

  # acceptance-no-payment
  test "a debt no bill pays shows Behind, that no payment plan reaches zero, and a press to add a bill" do
    create_debt_goal(create_loan(name: "Unpaid", owed: 10_000), target: Date.new(2027, 7, 1))

    get goals_url

    within_card("Unpaid") do
      assert_select "span", text: I18n.t("goals.status.behind")
      assert_select "p", text: I18n.t("goals.goal_card.no_payment_plan", target: "Jul 2027")
      assert_select "a[href=?]", new_recurring_transaction_path, text: I18n.t("goals.goal_card.add_bill")
    end
    assert_select "#goals-debt-free", text: I18n.t("goals.index.no_debt_free")
  end

  # acceptance-debt-free
  test "with two debt goals each paid by a bill, Goals leads with the debt-free month" do
    first = create_loan(name: "First", owed: 5_000, rate: 30)
    second = create_loan(name: "Second", owed: 6_000, rate: 20)
    pay_monthly(first, 1_000)
    pay_monthly(second, 1_000)
    create_debt_goal(first, target: Date.new(2027, 12, 1))
    create_debt_goal(second, target: Date.new(2027, 12, 1))
    debt_free = Goal::PayoffPlan.new(debt_family.reload).debt_free_in

    get goals_url

    assert_select "#goals-debt-free strong", text: I18n.t("goals.index.debt_free", month: I18n.l(debt_free, format: "%B %Y"))
    assert_select "#goals-debt-free", text: /#{Regexp.escape(I18n.t("goals.index.months_away", count: Goal::PayoffPlan.months_between(Date.new(2027, 1, 1), debt_free)))}/
  end

  # goals-no-summary
  test "Goals opens on the list with no summary of totals" do
    create_savings_goal("Trip")

    get goals_url

    assert_select "#goals-road li", 1
    assert_no_match "Contributed", response.body
  end

  # acceptance-order
  test "moving the debt goal above the savings goal makes it the top goal, and it stays" do
    create_savings_goal("Trip")
    debt = create_debt_goal(create_loan(name: "Loan", owed: 10_000))

    patch move_goal_url(debt, direction: "up")
    assert_redirected_to goals_path

    get goals_url
    assert_equal [ "Loan", "Trip" ], road_names
    assert_select "#goals-road li:first-child [aria-label=?] button[disabled]", I18n.t("goals.goal_card.order")
  end

  # acceptance-own-order
  test "on My order the owner moves a lower-rate debt goal first" do
    high = create_debt_goal(create_loan(name: "High", owed: 1_000, rate: 30))
    low = create_debt_goal(create_loan(name: "Low", owed: 1_000, rate: 10))

    get goals_url
    assert_equal [ "High", "Low" ], road_names
    assert_select "#goals-debt-strategy", text: /#{Regexp.escape(I18n.t("goals.index.debt_strategy.highest_rate"))}/

    # On highest rate first a debt goal does not pass another debt goal.
    patch move_goal_url(low, direction: "up")
    get goals_url
    assert_equal [ "High", "Low" ], road_names

    patch debt_strategy_goals_url, params: { debt_strategy: "my_order" }
    assert_redirected_to goals_path
    patch move_goal_url(low, direction: "up")

    get goals_url
    assert_equal [ "Low", "High" ], road_names
    assert_equal "my_order", debt_family.reload.debt_strategy
    assert high.reload.position > low.reload.position
  end

  test "an unknown debt strategy changes nothing" do
    patch debt_strategy_goals_url, params: { debt_strategy: "lowest_balance" }

    assert_response :unprocessable_entity
    assert_equal "highest_rate", debt_family.reload.debt_strategy
  end

  # acceptance-quarter
  test "a debt passing halfway is celebrated once, and its card keeps the half marked" do
    loan = create_loan(name: "Halfway", owed: 10_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 4_500)

    get goals_url
    assert_select "#goals-road article[data-goal-name=Halfway][data-goal-card-motion-kind-value=quarter]"
    within_card("Halfway") do
      assert_select "span", text: I18n.t("goals.goal_card.quarter_reached.q2", zero: Money.new(0, "USD").format(precision: 0))
      assert_select "span.bg-success[style='left: 50%']"
      assert_select "span.bg-container[style='left: 75%']"
    end
    assert_select "#goals-road article[data-goal-card-motion-record-url-value=?]", celebrate_quarter_goal_path(goal)
    assert_equal 0, goal.reload.quarters_celebrated, "opening Goals alone records nothing, so a prefetch never spends it"

    patch celebrate_quarter_goal_url(goal)
    assert_response :no_content
    assert_equal 2, goal.reload.quarters_celebrated

    get goals_url
    assert_select "#goals-road article[data-goal-card-motion-kind-value=quarter]", 0
    within_card("Halfway") do
      assert_select "span.bg-success[style='left: 50%']"
    end
  end

  test "a paid-off debt goal is listed among completed goals as Paid off with its day" do
    loan = create_loan(name: "Cleared", owed: 1_000)
    goal = create_debt_goal(loan)
    loan.update!(balance: 0)
    goal.reload.celebrate_payoff!

    get goals_url

    assert_select "#goals-road", 0
    assert_select "#goals-completed", text: /Cleared/
    assert_select "#goals-completed p", text: I18n.t("goals.closed_goal_row.paid_off", date: I18n.l(Date.current, format: :long), amount: Money.new(1_000, "USD").format(precision: 0))
    assert_select "#goals-completed span", text: I18n.t("goals.status.paid_off")
  end

  test "a savings goal names the month it is reached in" do
    goal = create_savings_goal("Trip")
    Goal.any_instance.stubs(:reached_in).returns(Date.new(2027, 9, 1))

    get goals_url

    within_card(goal.name) do
      assert_select "small", text: I18n.t("goals.goal_card.reached_in")
      assert_select "strong", text: "Sep 2027"
    end
  end

  # acceptance-add-debt-goal
  test "adding a debt goal on a COP loan shows it with what it owes, nothing paid down, and its target month" do
    loan = owned(create_loan(name: "Davivienda", owed: 40_000_000, currency: "COP"))

    get new_goal_url
    assert_select "input[type=radio][name='goal[goal_type]'][value=debt]"
    assert_select "select[name='goal[debt_account_id]'] optgroup[label=?] option", I18n.t("goals.debt_form.groups.loan"), text: "Davivienda"

    post goals_url, params: { goal: { goal_type: "debt", debt_account_id: loan.id, target_month: "2027-05" } }
    assert_redirected_to goals_path

    get goals_url
    within_card("Davivienda") do
      assert_select "span", text: Money.new(40_000_000, "COP").format(precision: 0)
      assert_select "strong", text: Money.new(0, "COP").format(precision: 0)
      assert_select "p", text: I18n.t("goals.goal_card.no_payment_plan", target: "May 2027")
    end
  end

  # acceptance-new-last
  test "a debt goal added on a credit card is listed last" do
    create_savings_goal("Trip")
    create_savings_goal("House")
    card = owned(create_card(name: "Visa", owed: 2_000))

    post goals_url, params: { goal: { goal_type: "debt", debt_account_id: card.id, target_month: "2027-12" } }

    get goals_url
    assert_equal [ "Trip", "House", "Visa" ], road_names
  end

  # acceptance-rate-order
  test "on highest rate first a COP loan whose month's rate is higher goes before a CAD card" do
    create_debt_goal(create_card(name: "CIBC", owed: 2_000, currency: "CAD", apr: 20))
    loan = owned(create_loan(name: "Davivienda", owed: 40_000_000, currency: "COP", rate: 30, stated_as: "ea"))

    post goals_url, params: { goal: { goal_type: "debt", debt_account_id: loan.id, target_month: "2027-12" } }

    get goals_url
    assert_equal [ "Davivienda", "CIBC" ], road_names
  end

  test "a debt goal without a target month is not saved, and the debt form says why" do
    loan = owned(create_loan(name: "Davivienda", owed: 1_000))

    post goals_url, params: { goal: { goal_type: "debt", debt_account_id: loan.id, target_month: "" } }

    assert_response :unprocessable_entity
    assert_select "[data-goal-type-target=debt]:not([hidden]) p.text-destructive"
    assert_equal 0, debt_family.goals.count
  end

  test "a debt that already has a goal is not offered again" do
    loan = owned(create_loan(name: "Taken", owed: 1_000))
    create_debt_goal(loan)
    owned(create_loan(name: "Free", owed: 1_000))

    get new_goal_url

    assert_select "select[name='goal[debt_account_id]'] option", text: "Free"
    assert_select "select[name='goal[debt_account_id]'] option", text: "Taken", count: 0
  end

  test "a debt goal's edit changes its name and target month, never what it started at" do
    goal = create_debt_goal(create_loan(name: "Davivienda", owed: 10_000), target: Date.new(2027, 5, 1))

    get edit_goal_url(goal)
    assert_select "input[name='goal[name]'][value=Davivienda]"
    assert_select "input[type=month][name='goal[target_month]'][value='2027-05']"
    assert_select "select[name='goal[debt_account_id]']", 0

    patch goal_url(goal), params: { goal: { name: "Car loan", target_month: "2027-09", target_amount: 1 } }

    assert_redirected_to goal_path(goal)
    goal.reload
    assert_equal "Car loan", goal.name
    assert_equal Date.new(2027, 9, 30), goal.target_date
    assert_equal 10_000, goal.target_amount
  end

  private
    def owned(account)
      account.update!(owner: @user)
      account
    end

    def road_names
      css_select("#goals-road article").map { |card| card["data-goal-name"] }
    end

    def within_card(name, &block)
      assert_select "#goals-road article[data-goal-name=?]", name, 1, &block
    end
end
