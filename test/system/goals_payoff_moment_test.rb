require "application_system_test_case"
require Rails.root.join("test/support/debt_goals_test_helper").to_s

# The payoff moment in a browser (goals spec #payoff-moment): it fills the
# screen the first time Goals opens after a loan reaches zero, Continue moves
# on to Goals with the next debt goal on top, and it never shows again.
class GoalsPayoffMomentSystemTest < ApplicationSystemTestCase
  include DebtGoalsTestHelper

  setup do
    @user = users(:empty)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    paid_off_first_of_two
  end

  # acceptance-paid-off, acceptance-paid-off-next, acceptance-paid-off-once
  test "the moment fills the screen once, and Continue shows the next debt goal on top" do
    visit goals_path

    within("dialog#goals-payoff-moment[open]") do
      assert_selector "h2", text: "Loan - Prestamo Juanca"
      assert_text I18n.t("goals.status.paid_off")
      assert_text I18n.t("goals.payoff_moment.debts_cleared", count: 2), wait: 10
      assert_selector "#goals-payoff-moment-unlock", text: "Loan - Juanca", wait: 10
      assert_selector "#goals-payoff-moment-countdown", text: /#{I18n.t("goals.payoff_moment.debt_free")}/i, wait: 10
    end
    size = page.evaluate_script(<<~JS)
      (() => { const r = document.getElementById("goals-payoff-moment").getBoundingClientRect();
               return [r.width, r.height, window.innerWidth, window.innerHeight]; })()
    JS
    assert_equal size[2..3], size[0..1], "the moment does not fill the screen"

    click_on I18n.t("goals.payoff_moment.continue")

    assert_no_selector "dialog#goals-payoff-moment"
    assert_selector "#goals-road li:first-child article[data-goal-name='Loan - Juanca']"
    assert_selector "#goals-completed", text: "Loan - Prestamo Juanca"

    visit goals_path
    assert_selector "#goals-road li:first-child article[data-goal-name='Loan - Juanca']"
    assert_no_selector "dialog#goals-payoff-moment"
    assert_selector "#goals-completed", text: I18n.t("goals.closed_goal_row.paid_off",
                                                     date: I18n.l(Date.current, format: :long),
                                                     amount: Money.new(40_000_000, "COP").format(precision: 0))
  end

  test "on a phone the moment reads without scrolling sideways" do
    page.current_window.resize_to(390, 844)

    visit goals_path

    assert_selector "dialog#goals-payoff-moment[open] #goals-payoff-moment-countdown", wait: 10
    assert_equal 0, page.evaluate_script("document.getElementById('goals-payoff-moment').scrollTop"),
                 "the moment opens scrolled past its top"
    assert page.evaluate_script(<<~JS), "the payoff moment scrolls sideways on a phone"
      [...document.querySelectorAll("#goals-payoff-moment section, #goals-payoff-moment dl")]
        .every((part) => part.getBoundingClientRect().right <= window.innerWidth)
    JS
    ring, seal, name = page.evaluate_script(<<~JS)
      ["[data-goal-payoff-moment-target=ring] svg", "[data-goal-payoff-moment-target=seal]", "#goals-payoff-moment-name"]
        .map((selector) => { const r = document.querySelector(selector).getBoundingClientRect(); return { top: r.top, bottom: r.bottom, width: r.width }; })
    JS
    assert_equal seal["width"], ring["width"], "the ring does not fill its seal"
    assert_operator ring["bottom"], :<=, name["top"], "the ring covers the debt's name"
  end
end
