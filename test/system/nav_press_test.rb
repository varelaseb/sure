require "application_system_test_case"

# A pressed tab, or sidebar page, is marked the moment it is pressed, the line
# along the top runs until its page shows, uncached main-screen navigations swap
# <main> to the target screen's DS::Skeleton, revisits keep their cached preview,
# and phone-bar tabs warm ahead of taps
# (docs/specs/navigation.spec.html#bar-press, #bar-press-skeleton, #bar-fast,
# #loading-skeleton-rule, #loading-speed-prefetch).
class NavPressTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
  end

  # acceptance-press
  test "on a phone, pressing an uncached Goals tab swaps main to Goals' skeleton with Goals marked and the line running" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path
    hold_back_and_time(goals_path)

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }

    assert_selector "#{bar} a[href='#{goals_path}'][aria-current=page]"
    assert_no_selector "#{bar} a[href='#{root_path}'][aria-current]"
    assert_current_path root_path
    assert_selector "nav[data-mobile-top-nav]", visible: true
    assert_selector bar, visible: true
    assert_selector "main#main [data-screen-skeleton-active='goals'] .bg-loader", minimum: 3
    assert_no_selector "main#main h1", text: @user.first_name
    assert_marked_and_line_at_once
    timing = page.evaluate_script("window.navPress")
    assert timing["skeletonAt"] && timing["skeletonAt"] - timing["pressAt"] < 100,
           "skeleton shown #{timing["skeletonAt"] ? timing["skeletonAt"] - timing["pressAt"] : "never"} ms after the press"
  end

  # acceptance-skeleton-revisit
  test "on a phone, revisiting cached Goals shows cached Goals at once with no skeleton replacing it" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_current_path goals_path
    assert_selector "main#main h1", text: "Goals"

    within(bar) { click_link "Home" }
    assert_current_path root_path
    assert_selector "main#main h1", text: @user.first_name
    assert_no_selector "html[data-turbo-preview]"
    assert_no_selector "html[aria-busy]"

    hold_back_and_time(goals_path)
    within(bar) { click_link "Goals" }

    assert_selector "main#main h1", text: "Goals"
    assert_no_selector "main#main [data-screen-skeleton-active]"
    assert_selector "#{bar} a[href='#{goals_path}'][aria-current=page]"
    assert page.evaluate_script("window.navPressHeld"), "the page was not held back"
    assert_selector ".turbo-progress-bar", visible: true
    assert_equal nav_indicator_color, page.evaluate_script("getComputedStyle(document.querySelector('.turbo-progress-bar')).backgroundColor")
  end

  # acceptance-skeleton-transactions
  test "on a phone, opening uncached Transactions from a link swaps main to Transactions' skeleton while the line runs" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path
    hold_back_and_time(transactions_path)

    page.execute_script(<<~JS, transactions_path)
      const link = document.createElement("a");
      link.href = arguments[0];
      link.textContent = "Open Transactions";
      link.id = "test-transactions-link";
      document.getElementById("main").prepend(link);
    JS

    find("#test-transactions-link").click

    assert_selector "main#main [data-screen-skeleton-active='transactions'] .bg-loader", minimum: 5
    assert_selector "nav[data-mobile-top-nav]", visible: true
    assert_selector "nav[data-viewport-target=bottomNav]", visible: true
    assert page.evaluate_script("window.navPressHeld"), "the page was not held back"
    assert_selector ".turbo-progress-bar", visible: true
  end

  test "on a desktop, pressing a sidebar page marks it at once and shows its skeleton" do
    visit root_path
    assert_selector "[data-app-layout-target='leftSidebar']"
    hold_back_and_time(transactions_path)

    sidebar = "nav[data-controller=nav-press]:not([data-viewport-target])"
    within(sidebar) { find("a[href='#{transactions_path}']").click }

    assert_selector "#{sidebar} a[href='#{transactions_path}'][aria-current=page]"
    assert_no_selector "#{sidebar} a[href='#{root_path}'][aria-current]"
    assert_current_path root_path
    assert_selector "main#main [data-screen-skeleton-active='transactions']"
    assert_selector "main#main [data-action='app-layout#toggleLeftSidebar']", visible: true
    assert_marked_and_line_at_once
  end

  test "Back to Home shows Home's real page marked, never a cached skeleton" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_current_path goals_path
    assert_selector "main#main h1", text: "Goals"

    go_back
    assert_current_path root_path
    assert_selector "main#main h1", text: @user.first_name
    assert_no_selector "main#main [data-screen-skeleton-active]"
    assert_selector "#{bar} a[href='#{root_path}'][aria-current=page]"
    assert_no_selector "#{bar} a[href='#{goals_path}'][aria-current]"
  end

  test "on a phone, pointerdown prefetches a phone-bar tab and click reuses it without double-fetching" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    # Wait for initial idle warming to settle, then clear cache via submit-start
    # and spy on fetch to isolate pointerdown prefetch + click reuse.
    page.execute_script(<<~JS)
      document.dispatchEvent(new CustomEvent("turbo:submit-start"));
      window.prefetchLog = [];
      const originalFetch = window.fetch;
      window.fetch = function(input, init) {
        const url = typeof input === "string" ? input : input.url;
        const headers = new Headers(init?.headers || (input instanceof Request ? input.headers : undefined));
        window.prefetchLog.push({
          pathname: new URL(url, document.baseURI).pathname,
          purpose: headers.get("X-Sec-Purpose")
        });
        return originalFetch.apply(this, arguments);
      };

      const goalsLink = document.querySelector("nav[data-viewport-target=bottomNav] a[href='/goals']");
      goalsLink.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true, button: 0 }));
    JS

    wait_until { page.evaluate_script("window.prefetchLog.some((r) => r.pathname === '/goals')") }

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_current_path goals_path
    assert_selector "main#main h1", text: "Goals"

    goals_fetches = page.evaluate_script("window.prefetchLog.filter((r) => r.pathname === '/goals')")
    assert_equal 1, goals_fetches.length, "expected pointerdown prefetch to be reused without a second fetch, got: #{goals_fetches.inspect}"
    assert_equal "prefetch", goals_fetches.first["purpose"]
  end

  test "on a phone, idle warming respects saveData and skips background tab warming" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    # Reconnect the phone bar controller under saveData = true and verify no idle fetches fire.
    page.execute_script(<<~JS)
      document.dispatchEvent(new CustomEvent("turbo:submit-start"));
      window.idleWarmLog = [];
      const originalFetch = window.fetch;
      window.fetch = function(input) {
        const url = typeof input === "string" ? input : input.url;
        window.idleWarmLog.push(new URL(url, document.baseURI).pathname);
        return originalFetch.apply(this, arguments);
      };

      Object.defineProperty(navigator, "connection", {
        configurable: true,
        value: { saveData: true, effectiveType: "4g" }
      });

      const nav = document.querySelector("nav[data-viewport-target=bottomNav]");
      const ctrl = window.Stimulus.getControllerForElementAndIdentifier(nav, "nav-press");
      ctrl.cancelIdleWarm();
      ctrl.scheduleIdleWarm();
    JS

    sleep 0.4
    assert_empty page.evaluate_script("window.idleWarmLog")
  end

  test "on a phone, idle warming warms sibling phone-bar tabs on normal connections and skips 2g" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    # Verify idle warming skips 2g
    page.execute_script(<<~JS)
      document.dispatchEvent(new CustomEvent("turbo:submit-start"));
      window.idleWarmLog = [];
      const originalFetch = window.fetch;
      window.fetch = function(input) {
        const url = typeof input === "string" ? input : input.url;
        window.idleWarmLog.push(new URL(url, document.baseURI).pathname);
        return originalFetch.apply(this, arguments);
      };

      Object.defineProperty(navigator, "connection", {
        configurable: true,
        value: { saveData: false, effectiveType: "2g" }
      });

      const nav = document.querySelector("nav[data-viewport-target=bottomNav]");
      const ctrl = window.Stimulus.getControllerForElementAndIdentifier(nav, "nav-press");
      ctrl.cancelIdleWarm();
      ctrl.scheduleIdleWarm();
    JS

    sleep 0.4
    assert_empty page.evaluate_script("window.idleWarmLog")

    # Now switch to 4g and trigger idle warming; sibling tabs (/goals) should warm.
    page.execute_script(<<~JS)
      Object.defineProperty(navigator, "connection", {
        configurable: true,
        value: { saveData: false, effectiveType: "4g" }
      });

      const nav = document.querySelector("nav[data-viewport-target=bottomNav]");
      const ctrl = window.Stimulus.getControllerForElementAndIdentifier(nav, "nav-press");
      ctrl.cancelIdleWarm();
      ctrl.scheduleIdleWarm();
    JS

    wait_until { page.evaluate_script("window.idleWarmLog.includes('/goals')") }
    warmed = page.evaluate_script("window.idleWarmLog")
    assert_includes warmed, goals_path
    refute_includes warmed, root_path
  end

  test "a fetch error restores main content and the previous tab mark" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path
    hold_back_and_time(goals_path)

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_selector "main#main [data-screen-skeleton-active='goals']"
    assert_selector "#{bar} a[href='#{goals_path}'][aria-current=page]"

    page.execute_script('document.dispatchEvent(new CustomEvent("turbo:fetch-request-error"))')

    assert_no_selector "main#main [data-screen-skeleton-active]"
    assert_selector "main#main h1", text: @user.first_name
    assert_selector "#{bar} a[href='#{root_path}'][aria-current=page]"
    assert_no_selector "#{bar} a[href='#{goals_path}'][aria-current]"
  end

  test "switching tabs while a prefetched visit is still in flight aborts the canceled visit" do
    page.driver.browser.manage.window.resize_to(390, 844)
    visit root_path

    bar = "nav[aria-label='Main'][data-viewport-target=bottomNav]"
    within(bar) { click_link "Goals" }
    assert_current_path goals_path
    assert_selector "main#main h1", text: "Goals"
    assert_no_selector "html[data-turbo-preview]"
    assert_no_selector "html[aria-busy]"

    # Hold Home's prefetch fetch open so we can verify that switching back to
    # Goals while Home's cached preview is active aborts Home's prefetch,
    # ignores any late resolution, and keeps the progress bar visible past
    # Turbo's 450ms fade-out window.
    page.execute_script(<<~JS)
      document.dispatchEvent(new CustomEvent("turbo:submit-start"));
      const originalFetch = window.fetch;
      window.homePrefetchAborted = false;
      window.fetch = function(input, init) {
        const url = new URL(typeof input === "string" ? input : input.url, document.baseURI);
        if (url.pathname === "/") {
          return new Promise((resolve) => {
            init?.signal?.addEventListener("abort", () => {
              window.homePrefetchAborted = true;
            }, { once: true });
            window.resolveStaleHomeFetch = () => resolve(
              new Response("<html><body><main id='main'><h1>Stale Home</h1></main></body></html>", {
                status: 200,
                headers: { "Content-Type": "text/html" }
              })
            );
          });
        }
        return originalFetch.apply(this, arguments);
      };
    JS

    within(bar) { click_link "Home" }
    assert_current_path root_path
    assert_selector "main#main h1", text: @user.first_name

    hold_back_and_time(goals_path)
    within(bar) { click_link "Goals" }

    assert_selector "main#main h1", text: "Goals"
    assert_selector "#{bar} a[href='#{goals_path}'][aria-current=page]"
    assert page.evaluate_script("window.homePrefetchAborted"), "expected canceled Home prefetch to abort"
    assert page.evaluate_script("window.navPressHeld"), "the page was not held back"
    assert_selector ".turbo-progress-bar", visible: true

    page.execute_script("window.resolveStaleHomeFetch?.()")
    sleep 0.55
    assert_selector "main#main h1", text: "Goals"
    assert_selector ".turbo-progress-bar", visible: true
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
          if (!window.navPress.skeletonAt && document.querySelector("main#main [data-screen-skeleton-active]")) window.navPress.skeletonAt = performance.now();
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
