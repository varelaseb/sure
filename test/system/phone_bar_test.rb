require "application_system_test_case"

# On a phone the bar holds Home, Goals and Assistant, and the top bar only the
# logo, Insights, the privacy toggle and the profile menu (docs/specs/navigation.spec.html).
class PhoneBarTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    page.driver.browser.manage.window.resize_to(390, 844)
  end

  test "Home shows the three tabs, the profile menu keeps Settings and Log out, and Goals opens Goals" do
    visit root_path

    within "nav[data-viewport-target=bottomNav]" do
      assert_equal %w[Home Goals Assistant], all("a").map { |link| link.text.strip }
    end

    within "nav[data-mobile-top-nav]" do
      assert_no_selector "button[data-action*='openMobileSidebar']"
      find("button[aria-label='#{I18n.t("users.user_menu.aria_label", default: "Open account menu")}']").click
      assert_text I18n.t("users.user_menu.settings")
      assert_text I18n.t("users.user_menu.log_out")
    end

    find("body").send_keys(:escape)
    within("nav[data-viewport-target=bottomNav]") { click_link "Goals" }

    assert_current_path goals_path
    assert_selector "nav[data-viewport-target=bottomNav] a[href='#{goals_path}'][aria-current=page]"
  end

  test "the top bar's privacy toggle hides amounts on a phone" do
    visit root_path

    within "nav[data-mobile-top-nav]" do
      toggle = find("button[data-privacy-mode-target=toggle]")
      assert_equal "false", toggle["aria-pressed"]
      toggle.click
      assert_selector "button[data-privacy-mode-target=toggle][aria-pressed=true]"
    end
    assert_selector "html.privacy-mode", visible: :all
  end
end
