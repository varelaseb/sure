require "test_helper"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# The payoff moment on Goals (goals spec #payoff-moment): shown the first time
# Goals opens after a debt goal reaches zero, recorded once it is on screen.
class GoalsPayoffMomentTest < ActionDispatch::IntegrationTest
  include DebtGoalsTestHelper

  setup do
    travel_to Date.new(2027, 1, 10)
    @user = users(:empty)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
    @first, @second = paid_off_first_of_two
  end

  # acceptance-paid-off
  test "the moment shows the loan paid off, what it took, the ladder, what it unlocks, and the debt-free month" do
    get goals_url

    plan = Goal::PayoffPlan.new(debt_family)
    now = plan.projection_for(@second).paid_off_in
    was = Goal::PayoffPlan.new(debt_family, debt_goals: [ @second ]).projection_for(@second).paid_off_in

    assert_select "dialog#goals-payoff-moment[aria-labelledby=goals-payoff-moment-name]" do
      assert_select "h2#goals-payoff-moment-name", text: "Loan - Prestamo Juanca"
      assert_select "span.sr-only", text: I18n.t("goals.payoff_moment.owed", amount: cop(0))
      assert_select "span", text: I18n.t("goals.status.paid_off")
      assert_select "span", text: I18n.l(Date.current, format: :long)

      assert_select "#goals-payoff-moment-took" do
        assert_select "dd", text: cop(40_000_000)
        assert_select "dd", text: I18n.t("goals.payoff_moment.took_months", count: 14)
        assert_select "dd", text: /#{Regexp.escape(cop(560_000))}/
      end

      assert_select "#goals-payoff-moment-ladder" do
        assert_select "strong span.sr-only", text: "1"
        assert_select "strong", text: /#{I18n.t("goals.payoff_moment.of_total", total: 2)}\z/
        assert_select "p", text: /#{I18n.t("goals.payoff_moment.debts_cleared", count: 2)}\z/
        assert_select "li[data-paid=true]", text: /Loan - Prestamo Juanca/
        assert_select "li[data-paid=false]", text: /Loan - Juanca/
      end

      assert_select "#goals-payoff-moment-unlock" do
        assert_select "p", text: "Loan - Juanca"
        assert_select "span.sr-only", text: cop(6_400_000)
        assert_select "p", text: I18n.t("goals.payoff_moment.rolled_over", own: cop(900_000), rolled: cop(5_500_000))
        assert_select "del", text: I18n.l(was, format: "%B %Y")
        assert_select "span", text: I18n.l(now, format: "%B %Y")
        assert_select "span", text: I18n.t("goals.payoff_moment.months_sooner", count: Goal::PayoffPlan.months_between(now, was))
      end

      assert_select "#goals-payoff-moment-countdown" do
        assert_select "p", text: I18n.l(now, format: "%B %Y")
        assert_select "strong", text: plan.months_until(now).to_s
      end

      assert_select "a[href=?]", goals_path, text: I18n.t("goals.payoff_moment.continue")
    end
  end

  # Opening Goals alone records nothing: a prefetch of the page must not spend
  # the moment before it is seen.
  test "the moment stays due until it is recorded as shown" do
    get goals_url
    get goals_url

    assert_select "dialog#goals-payoff-moment"
    assert @first.reload.payoff_moment_due?
  end

  # acceptance-paid-off-next, acceptance-paid-off-once
  test "once shown, Goals lists the next debt goal first and the paid one among completed goals" do
    patch celebrate_payoff_goal_url(@first)
    assert_response :no_content

    get goals_url

    assert_select "dialog#goals-payoff-moment", 0
    assert_equal "Loan - Juanca", css_select("#goals-road article").first["data-goal-name"]
    assert_select "#goals-road article[data-goal-name=?]", "Loan - Prestamo Juanca", 0
    assert_select "#goals-completed p",
                  text: I18n.t("goals.closed_goal_row.paid_off", date: I18n.l(Date.current, format: :long), amount: cop(40_000_000))
    assert_select "#goals-completed span", text: I18n.t("goals.status.paid_off")
  end

  test "recording it twice changes nothing" do
    patch celebrate_payoff_goal_url(@first)
    completed_at = @first.reload.payoff_celebrated_at

    patch celebrate_payoff_goal_url(@first)

    assert_response :no_content
    assert_equal completed_at, @first.reload.payoff_celebrated_at
  end

  test "another family's goal cannot be recorded" do
    other = families(:dylan_family).goals.first

    patch celebrate_payoff_goal_url(other)

    assert_redirected_to goals_path
  end

  private
    def cop(amount)
      Money.new(amount, "COP").format(precision: 0)
    end
end
