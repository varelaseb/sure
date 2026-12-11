require "application_system_test_case"

# Opening or closing a sidebar animates its width, which resizes the charts
# beside it on every frame. Charts that redrew on each of those frames made the
# animation stutter; they now stretch their drawing during the animation and
# draw once, at the size the animation ends on (utils/settled_resize).
class ChartSidebarResizeTest < ApplicationSystemTestCase
  include EntriesTestHelper
  NET_WORTH = "#main [data-controller~='time-series-chart']".freeze

  setup do
    sign_in users(:family_admin)
    page.driver.browser.manage.window.resize_to(1100, 900)
    visit account_path(accounts(:depository))
    assert_selector "[data-app-layout-target='leftSidebar']"
    assert_selector "#{NET_WORTH} svg"
    wait_until_settled
  end

  teardown do
    page.execute_script("localStorage.clear()") rescue nil
  end

  test "a sidebar animation redraws the chart at most once, at its final size" do
    page.execute_script(<<~JS)
      // The charts that redraw through SettledResize.
      window.__charts = Array.from(document.querySelectorAll("#main [data-controller]"))
        .filter((el) => el.dataset.controller.split(" ").includes("time-series-chart"));
      window.__draws = window.__charts.map(() => 0);
      window.__widths = window.__charts.map((chart) => chart.querySelector("svg")?.parentElement.clientWidth);
      new MutationObserver((mutations) => mutations.forEach((m) => m.addedNodes.forEach((node) => {
        if (node.nodeName !== "svg") return;
        const i = window.__charts.findIndex((chart) => chart.contains(node));
        if (i >= 0) window.__draws[i]++;
      }))).observe(document.getElementById("main"), { childList: true, subtree: true });
    JS
    before = net_worth_width
    toggle_left_sidebar
    wait_until_settled(changed_from: before)

    charts = nil
    page.document.synchronize(10) do
      charts = page.evaluate_script(<<~JS)
        window.__charts.map((chart, i) => {
          const svg = chart.querySelector("svg");
          const width = svg?.parentElement.clientWidth;
          return { name: `${i}:${chart.dataset.controller}`, draws: window.__draws[i], resized: width !== window.__widths[i],
                   // Drawn at its container's width, in its drawing coordinates too,
                   // and not stretched (a stretched drawing carries preserveAspectRatio).
                   fits: !!svg && Number(svg.getAttribute("width")) === width &&
                     (!svg.hasAttribute("viewBox") || Number(svg.getAttribute("viewBox").split(/[ ,]+/)[2]) === width) &&
                     !svg.hasAttribute("preserveAspectRatio") };
        })
      JS
      # Only charts whose width changed.
      raise Capybara::ExpectationNotMet, "a resized chart is still stretched: #{charts.inspect}" unless charts.all? { |chart| !chart["resized"] || chart["fits"] }
    end
    assert_operator charts.size, :>=, 1, "expected the account's time-series chart: #{charts.inspect}"
    draws = charts.to_h { |chart| [ chart["name"], chart["draws"] ] }
    puts "chart sidebar resize draws: #{draws.inspect}"
    charts.select { |chart| chart["resized"] }.each do |chart|
      assert_operator chart["draws"], :>=, 1, "#{chart["name"]} changed width but was never redrawn"
    end
    # One draw as the animation ends; a loaded machine can stall long enough
    # mid-animation to settle once early, so allow a second. Redrawing on every
    # frame was 6-7 draws per chart.
    draws.each do |chart, count|
      assert_operator count, :<=, 2, "#{chart} was drawn #{count} times during one sidebar animation"
    end
  end

  test "the chart's dates keep their shape and their place at the edges while a sidebar animates" do
    assert_selector "#{NET_WORTH} svg .tick text", count: 2
    page.execute_script(<<~JS)
      window.__labels = [];
      window.__sample = () => {
        const element = document.querySelector("#{NET_WORTH}");
        const container = element.getBoundingClientRect();
        const svg = element.querySelector("svg");
        const [first, last] = Array.from(element.querySelectorAll("svg .tick text")).map((t) => t.getBoundingClientRect());
        // Only frames where the drawing fills its container.
        const painted = svg && Math.round(Number(svg.getAttribute("width"))) === Math.round(container.width);
        if (first && last && painted) window.__labels.push([Math.round(container.width), first.left - container.left, container.right - last.right, first.width, last.width]);
      };
      // The settled baseline, before the toggle.
      window.__sample();
    JS
    before = net_worth_width
    step_left_sidebar
    wait_until_settled(changed_from: before)
    page.execute_script("window.__sample()")

    samples = page.evaluate_script("window.__labels")
    widths = samples.map(&:first)
    assert_equal before, widths.first, "sampling began after the animation had started"
    assert_equal net_worth_width, widths.last, "sampling ended before the animation finished"
    assert widths.any? { |width| width != widths.first && width != widths.last }, "no sample fell inside the animation: #{widths.uniq.inspect}"

    spread = samples.transpose.drop(1).map { |values| (values.max - values.min).round(1) }
    puts "date labels (left gap, right gap, widths) spread: #{spread.inspect}"
    assert spread.all? { |value| value <= 2 }, "the dates moved or changed shape during the animation: #{spread.inspect}"
  end

  # A quick drag back and forth can bring a chart back to the size it was drawn
  # at before it settles; its drawing must not stay stretched to the last size.
  test "a chart resized and back before it settles fits its container again" do
    result = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      const element = document.querySelector("#{NET_WORTH}");
      const original = element.clientWidth;
      element.style.width = Math.round(original * 0.6) + "px";
      requestAnimationFrame(() => requestAnimationFrame(() => {
        element.style.width = "";
        requestAnimationFrame(() => requestAnimationFrame(() => {
          const svg = element.querySelector("svg");
          done({ container: element.clientWidth, svg: Number(svg.getAttribute("width")), original, stretched: svg.hasAttribute("preserveAspectRatio") });
        }));
      }));
    JS

    assert_equal result["original"], result["container"]
    assert_equal result["container"], result["svg"], "the chart's drawing stayed stretched to the intermediate size: #{result.inspect}"
    assert_not result["stretched"], "the chart is back at its drawn size but still marked as stretched (preserveAspectRatio)"
  end

  # Only a width transition that can resize the chart (a sidebar beside it)
  # holds its redraw back until it ends; one elsewhere on the page, or out of
  # the layout, must not.
  test "a width transition elsewhere on the page does not hold back a resized chart's redraw" do
    {
      "in a box of its own" => "const box = document.createElement('div'); box.append(bar); document.body.append(box);",
      "fixed, directly in the body" => "bar.style.position = 'fixed'; bar.style.top = '0'; document.body.append(bar);"
    }.each do |where, place|
      visit account_path(accounts(:depository))
      assert_selector "#{NET_WORTH} svg"
      wait_until_settled

      elapsed = page.evaluate_async_script(<<~JS)
        const done = arguments[0];
        const bar = document.createElement("div");
        bar.style.cssText = "width: 0; height: 1px; transition: width 3s linear";
        #{place}
        requestAnimationFrame(() => requestAnimationFrame(() => {
          bar.style.width = "200px";
          requestAnimationFrame(() => {
            const element = document.querySelector("#{NET_WORTH}");
            const started = performance.now();
            element.style.width = Math.round(element.clientWidth * 0.6) + "px";
            const check = () => {
              const svg = element.querySelector("svg");
              if (svg && Number(svg.getAttribute("width")) === element.clientWidth && !svg.hasAttribute("preserveAspectRatio")) done(performance.now() - started);
              else if (performance.now() - started > 3000) done(null);
              else requestAnimationFrame(check);
            };
            requestAnimationFrame(check);
          });
        }));
      JS

      assert elapsed, "the resized chart was never redrawn (transition #{where})"
      assert_operator elapsed, :<, 700, "the resized chart waited for an unrelated transition #{where} (#{elapsed.round} ms)"
    end
  end

  # A Turbo morph can replace a sidebar while it animates; its transition then
  # never reports an end, and must not hold back every later redraw.
  test "a sidebar removed mid-animation does not hold back a resized chart's redraw" do
    page.execute_script(%(if (!document.querySelector("[name='csrf-token']")) { const m = document.createElement("meta"); m.name = "csrf-token"; m.content = "test"; document.head.append(m) }))
    elapsed = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      document.querySelector("[data-action='app-layout#toggleLeftSidebar']").click();
      setTimeout(() => {
        document.querySelector("[data-app-layout-target='leftSidebar']").remove();
        setTimeout(() => {
          const element = document.querySelector("#{NET_WORTH}");
          const started = performance.now();
          element.style.width = Math.round(element.clientWidth * 0.6) + "px";
          const check = () => {
            const svg = element.querySelector("svg");
            if (svg && Number(svg.getAttribute("width")) === element.clientWidth && !svg.hasAttribute("preserveAspectRatio")) done(performance.now() - started);
            else if (performance.now() - started > 3000) done(null);
            else requestAnimationFrame(check);
          };
          requestAnimationFrame(check);
        }, 500);
      }, 80);
    JS

    assert elapsed, "the resized chart was never redrawn"
    assert_operator elapsed, :<, 700, "the resized chart waited for the removed sidebar's transition (#{elapsed.round} ms)"
  ensure
    page.execute_script("localStorage.clear()") rescue nil
  end

  # A width transition around a chart must redraw it at its end, not a settle
  # delay after the sidebar has stopped. The sidebar's layout classes animate
  # only its width, so this test sets the max-width transition it covers.
  test "a sidebar's max-width animation redraws the chart as it ends" do
    result = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      const chart = document.querySelector("#{NET_WORTH}");
      const sidebar = document.querySelector("[data-app-layout-target='leftSidebar']");
      let ended = null; let drawn = null;
      sidebar.addEventListener("transitionend", (event) => { if (event.propertyName === "max-width") ended ??= performance.now(); });
      new MutationObserver((mutations) => {
        if (ended !== null && drawn === null && mutations.some((m) => Array.from(m.addedNodes).some((n) => n.nodeName === "svg"))) drawn = performance.now();
      }).observe(chart, { childList: true, subtree: true });
      sidebar.style.transition = "max-width 300ms linear";
      sidebar.getBoundingClientRect();
      // 60px narrower than it is now, as an arrow key or a reset would.
      const width = Math.round(sidebar.getBoundingClientRect().width) - 60;
      document.querySelector("[data-controller~='sidebar-resize']").style.setProperty("--left-sidebar-width", `${width}px`);
      setTimeout(() => done({ ended, drawn }), 1200);
    JS

    assert result["ended"], "the sidebar's max-width never animated: #{result.inspect}"
    assert result["drawn"], "the chart was not redrawn after the animation: #{result.inspect}"
    assert_operator result["drawn"] - result["ended"], :<, 80, "the chart waited out the settle delay after the sidebar stopped: #{result.inspect}"
  end

  # A height change (a dialog sized to the window)
  # is drawn at once: a vertical stretch would distort the charts' fixed
  # margins until the settle.
  test "a chart whose height changes is redrawn at that height at once" do
    result = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      const element = document.querySelector("#{NET_WORTH}");
      const height = element.clientHeight + 120;
      element.style.height = `${height}px`;
      requestAnimationFrame(() => requestAnimationFrame(() => {
        const svg = element.querySelector("svg");
        done({ height, container: element.clientHeight, svg: Number(svg.getAttribute("height")), viewBox: Number(svg.getAttribute("viewBox").split(/[ ,]+/)[3]), stretched: svg.hasAttribute("preserveAspectRatio") });
      }));
    JS

    assert_equal result["height"], result["container"], "the container didn't take the new height: #{result.inspect}"
    assert_equal result["container"], result["svg"], "not drawn at the new height: #{result.inspect}"
    assert_equal result["container"], result["viewBox"], "drawn at the old height and stretched: #{result.inspect}"
    assert_not result["stretched"], "the drawing is stretched: #{result.inspect}"
  end

  private
    def toggle_left_sidebar
      # The toggle saves the preference first; the test layout has no csrf meta tag.
      page.execute_script(%(if (!document.querySelector("[name='csrf-token']")) { const m = document.createElement("meta"); m.name = "csrf-token"; m.content = "test"; document.head.append(m) }))
      find("[data-action='app-layout#toggleLeftSidebar']").click
    end

    # Toggles the left sidebar and moves its width transition through its
    # duration in `steps`, calling window.__sample() after each step is
    # painted. Left to run on the clock, the 300ms transition could paint only
    # its first and last frames on a slow machine. The transition is paused as
    # it starts and finished after the last step, so the charts see its end.
    def step_left_sidebar(steps: 20)
      page.execute_script(<<~JS)
        window.__transition = null;
        document.addEventListener("transitionrun", function pause(event) {
          if (event.propertyName !== "width" || event.target.dataset.appLayoutTarget !== "leftSidebar") return;
          document.removeEventListener("transitionrun", pause);
          window.__transition = event.target.getAnimations().find((animation) => animation.transitionProperty === "width");
          window.__transition.pause();
        });
      JS
      toggle_left_sidebar
      page.evaluate_async_script(<<~JS, steps)
        const [steps, done] = arguments;
        // Resize observers run after requestAnimationFrame callbacks and before
        // the paint, so a task queued from one sees what the frame showed.
        const afterPaint = (fn) => requestAnimationFrame(() => setTimeout(fn, 0));
        const step = (i) => {
          const transition = window.__transition;
          if (i > steps) { transition.finish(); done(); return; }
          transition.currentTime = transition.effect.getComputedTiming().duration * i / steps;
          afterPaint(() => { window.__sample(); step(i + 1); });
        };
        const started = () => window.__transition ? step(0) : requestAnimationFrame(started);
        started();
      JS
    end

    def net_worth_width
      page.evaluate_script(%(document.querySelector(#{NET_WORTH.to_json}).clientWidth))
    end

    # Waits (bounded) until the net worth chart is drawn at its container's
    # size, unstretched, and that size has held for two checks in a row (and,
    # with changed_from, differs from that width).
    def wait_until_settled(changed_from: nil)
      last = nil
      page.document.synchronize(10) do
        state = page.evaluate_script(<<~JS)
          (() => {
            const element = document.querySelector(#{NET_WORTH.to_json});
            const svg = element.querySelector("svg");
            const viewBox = svg && Number(svg.getAttribute("viewBox").split(/[ ,]+/)[2]);
            return { width: element.clientWidth, drawn: !!svg && Number(svg.getAttribute("width")) === element.clientWidth && viewBox === element.clientWidth && !svg.hasAttribute("preserveAspectRatio") };
          })()
        JS
        stable = last && last["width"] == state["width"]
        last = state
        settled = state["drawn"] && stable && (changed_from.nil? || state["width"] != changed_from)
        raise Capybara::ExpectationNotMet, "the chart has not settled: #{state.inspect}" unless settled
      end
    end
end
