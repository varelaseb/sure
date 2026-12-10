require "application_system_test_case"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# A debt goal's page in the browser (goals spec #goals-debt-detail,
# #goals-extra): the projection chart the controller draws and the extra
# amount slider.
class DebtGoalPageSystemTest < ApplicationSystemTestCase
  include DebtGoalsTestHelper

  TODAY = Date.new(2026, 1, 10)

  setup do
    @user = users(:empty)
    @user.update!(
      preferences: (@user.preferences || {}).merge("preview_features_enabled" => true),
      show_ai_sidebar: false
    )
    # Signed in on the real clock, with TODAY in the past: see
    # GoalProjectionChartTest.
    sign_in @user
  end

  # acceptance-projection
  test "the goal shows each month to the payoff with its payment, interest and owed at its end, the target marked" do
    travel_to TODAY do
      goal = create_goal
      visit goal_path(goal)

      within "table" do
        assert_selector "tbody tr", count: 6
        assert_selector "tbody tr:first-child", text: "January 2026"
        assert_selector "tbody tr:first-child", text: "$2,000"
        assert_selector "tbody tr:first-child", text: "$100"
        assert_selector "tbody tr:first-child", text: "$8,100"
        assert_selector "tbody tr:nth-child(4)", text: "April 2026"
        assert_selector "tbody tr:nth-child(4)", text: "Target"
        assert_selector "tbody tr:last-child", text: "Paid off"
      end

      assert_selector "[data-controller='debt-projection-chart'] svg rect.bar", count: 6
      assert_selector "[data-controller='debt-projection-chart'] svg text", text: "Target"
    end
  end

  # acceptance-extra
  test "setting an extra amount a month shows how much sooner the loan is paid off and the interest saved" do
    travel_to TODAY do
      goal = create_goal
      saved = goal.payoff_with_extra(1_200).interest_saved.format(precision: 0)
      visit goal_path(goal)

      slider = find("##{ActionView::RecordIdentifier.dom_id(goal, :extra_amount)}")
      page.execute_script(<<~JS, slider)
        const input = arguments[0];
        input.value = "1200";
        input.dispatchEvent(new Event("input", { bubbles: true }));
      JS

      assert_selector "[data-testid='debt-extra-sooner']", text: "2 months sooner"
      assert_selector "[data-testid='debt-extra-sooner']", text: "April 2026"
      assert_selector "[data-testid='debt-extra-interest']", text: saved
      assert_text "$1,200 a month"
      assert_equal "1200", find("##{ActionView::RecordIdentifier.dom_id(goal, :extra_amount)}").value
      assert_current_path goal_path(goal)
    end
  end

  private
    def create_goal
      loan = create_loan(name: "Loan - Juanca", owed: 10_000, rate: 12, paid: "added", day: 25)
      pay_monthly(loan, 2_000)
      create_debt_goal(loan, target: Date.new(2026, 4, 1))
    end
end
