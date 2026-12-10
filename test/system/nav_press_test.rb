require "application_system_test_case"

# A pressed tab, or sidebar page, is marked the moment it is pressed, and the
# line along the top runs until its page shows (docs/specs/navigation.spec.html#bar-press).
class NavPressTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  test "on a phone, pressing Goals marks it at once with Home still showing and the line running" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path
    hold_back_and_time(goals_path)

    bar = "nav[data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }

    assert_selector "#{bar} a[href='#{goals_path}'][aria-current=page]"
    assert_no_selector "#{bar} a[href='#{root_path}'][aria-current]"
    assert_current_path root_path
    assert_selector "h1", text: @user.first_name
    assert_marked_and_line_at_once
  end

  test "on a desktop, pressing a sidebar page marks it at once" do
    visit root_path
    hold_back_and_time(transactions_path)

    sidebar = "nav[data-controller=nav-press]:not([data-viewport-target])"
    within(sidebar) { find("a[href='#{transactions_path}']").click }

    assert_selector "#{sidebar} a[href='#{transactions_path}'][aria-current=page]"
    assert_no_selector "#{sidebar} a[href='#{root_path}'][aria-current]"
    assert_current_path root_path
    assert_marked_and_line_at_once
  end

  test "Back to Home shows Home marked, not the tab pressed from it" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    bar = "nav[data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_current_path goals_path

    go_back
    assert_current_path root_path
    assert_selector "#{bar} a[href='#{root_path}'][aria-current=page]"
    assert_no_selector "#{bar} a[href='#{goals_path}'][aria-current]"
  end

  private

    # Holds the page at `path` back from arriving, and records when the press,
    # the item's mark and the line along the top happen.
    def hold_back_and_time(path)
      page.execute_script(<<~JS, path)
        const path = arguments[0];
        const originalFetch = window.fetch;
        window.fetch = (url, init) =>
          new URL(url, location.href).pathname === path ? new Promise(() => {}) : originalFetch(url, init);

        document.addEventListener("click", () => { window.navPress = { pressAt: performance.now() }; }, { capture: true, once: true });
        new MutationObserver(() => {
          if (!window.navPress) return;
          if (!window.navPress.markAt && document.querySelector(`a[href='${path}'][aria-current=page]`)) window.navPress.markAt = performance.now();
          if (!window.navPress.lineAt && document.querySelector(".turbo-progress-bar")) window.navPress.lineAt = performance.now();
        }).observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ["aria-current"] });
      JS
    end

    def assert_marked_and_line_at_once
      assert_selector ".turbo-progress-bar", visible: :all
      timing = page.evaluate_script("window.navPress")
      assert timing["markAt"] - timing["pressAt"] < 100, "marked #{timing["markAt"] - timing["pressAt"]} ms after the press"
      assert timing["lineAt"] - timing["pressAt"] < 100, "line shown #{timing["lineAt"] - timing["pressAt"]} ms after the press"
    end
end
