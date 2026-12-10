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
    # the item's mark and the line along the top happen. Turbo fetches through
    # its own reference, so the hold hands Turbo a response that never comes;
    # holding with preventDefault would also hold back the line, which starts
    # only once the request does.
    def hold_back_and_time(path)
      page.execute_script(<<~JS, path)
        const path = arguments[0];
        document.addEventListener("turbo:before-fetch-request", (event) => {
          if (event.detail.url.pathname !== path) return;
          event.detail.fetchRequest = { response: new Promise(() => {}) };
          window.navPressHeld = true;
        }, { capture: true });

        document.addEventListener("click", () => { window.navPress = { pressAt: performance.now() }; }, { capture: true, once: true });
        new MutationObserver(() => {
          if (!window.navPress) return;
          if (!window.navPress.markAt && document.querySelector(`a[href='${path}'][aria-current=page]`)) window.navPress.markAt = performance.now();
          if (!window.navPress.lineAt && document.querySelector(".turbo-progress-bar")) window.navPress.lineAt = performance.now();
        }).observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ["aria-current"] });
      JS
    end

    def assert_marked_and_line_at_once
      assert page.evaluate_script("window.navPressHeld"), "the page was not held back"
      assert_selector ".turbo-progress-bar", visible: true
      assert_equal nav_indicator_color, page.evaluate_script("getComputedStyle(document.querySelector('.turbo-progress-bar')).backgroundColor")
      timing = page.evaluate_script("window.navPress")
      assert timing["markAt"] - timing["pressAt"] < 100, "marked #{timing["markAt"] - timing["pressAt"]} ms after the press"
      assert timing["lineAt"] - timing["pressAt"] < 100, "line shown #{timing["lineAt"] - timing["pressAt"]} ms after the press"
    end

    def nav_indicator_color
      page.evaluate_script(<<~JS)
        (() => {
          const probe = document.createElement("div");
          probe.style.backgroundColor = "var(--color-nav-indicator)";
          document.body.append(probe);
          const color = getComputedStyle(probe).backgroundColor;
          probe.remove();
          return color;
        })()
      JS
    end
end
