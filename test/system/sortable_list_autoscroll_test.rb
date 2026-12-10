require "application_system_test_case"

# A held item near the top or bottom of the scrolling box scrolls it, so it
# can be dropped past the rows that were on screen. Selenium cannot drive
# native drag and drop, so drags are dispatched DragEvents
# as in RulesTest.
class SortableListAutoscrollTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    page.driver.browser.manage.window.resize_to(1200, 700)
  end

  test "a rule dragged to the bottom edge scrolls the list and can be dropped below what was on screen" do
    rules = 30.times.map do |index|
      @user.family.rules.create!(name: "Rule #{format('%02d', index)}", resource_type: "transaction",
        actions: [ Rule::Action.new(action_type: "exclude_transaction") ])
    end
    sign_in @user
    visit rules_path
    first = "[data-sortable-list-id='rule:#{rules.first.id}']"
    assert_selector first

    result = page.evaluate_async_script(<<~JS, first)
      const [sourceSelector] = arguments;
      const done = arguments[arguments.length - 1];
      // The box that scrolls the list (the rules page's layout scrolls an
      // inner column, the dashboard #main).
      const scrollerOf = (element) => {
        for (let node = element.parentElement; node; node = node.parentElement) {
          if (/auto|scroll/.test(getComputedStyle(node).overflowY) && node.scrollHeight > node.clientHeight) return node;
        }
        return document.scrollingElement;
      };
      const source = document.querySelector(sourceSelector);
      const main = scrollerOf(source);
      const box = main.getBoundingClientRect();
      const bottom = Math.min(box.bottom, window.innerHeight);
      const x = box.left + box.width / 2;
      const dataTransfer = new DataTransfer();
      const fire = (element, type, y) => element.dispatchEvent(new DragEvent(type,
        { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      // A browser sends dragover repeatedly while the pointer is still.
      const holdAt = (y, ms, then) => {
        const timer = setInterval(() => fire(document.elementFromPoint(x, y) || main, "dragover", y), 50);
        setTimeout(() => { clearInterval(timer); then(); }, ms);
      };
      const start = main.scrollTop;
      const visibleRows = Array.from(document.querySelectorAll("[data-sortable-list-id^='rule:']"))
        .filter((row) => row.getBoundingClientRect().bottom <= bottom).length;

      fire(source, "dragstart", box.top + 10);
      holdAt(bottom - 8, 1000, () => {
        const scrolled = main.scrollTop - start;
        const middle = (box.top + bottom) / 2;
        holdAt(middle, 300, () => {
          const settled = main.scrollTop;
          holdAt(middle, 300, () => {
            // Measured before the drop, which moves the rows themselves.
            const stillWhileMiddle = main.scrollTop - settled;
            const target = document.elementFromPoint(x, middle);
            fire(target, "drop", middle);
            fire(source, "dragend", middle);
            done({ scrolled, stillWhileMiddle, visibleRows });
          });
        });
      });
    JS

    assert_operator result["scrolled"], :>, 200, "holding at the bottom edge did not scroll the list: #{result.inspect}"
    assert_equal 0, result["stillWhileMiddle"], "the list kept scrolling with the pointer away from the edges"

    moved_to = nil
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Capybara.default_max_wait_time
    loop do
      moved_to = @user.family.rules.ordered.pluck(:id).index(rules.first.id)
      # The family already has a rule, so the first new one starts at index 1:
      # wait for the index the assertion needs, not just any move.
      break if moved_to >= result["visibleRows"] || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.05
    end
    assert_operator moved_to, :>=, result["visibleRows"], "the rule was not dropped below the rows that were on screen"
  end

  # The rows move under a pointer that may not move at all; the drop position
  # has to follow them without waiting for the next pointer event.
  test "the drop position follows the rows as the list scrolls under a still pointer" do
    # Tall enough that the pointer at the bottom edge isn't over the dragged
    # (first) row itself, where no drop position shows.
    page.driver.browser.manage.window.resize_to(1200, 1000)
    rules = 30.times.map do |index|
      @user.family.rules.create!(name: "Rule #{format('%02d', index)}", resource_type: "transaction",
        actions: [ Rule::Action.new(action_type: "exclude_transaction") ])
    end
    sign_in @user
    visit rules_path
    first = "[data-sortable-list-id='rule:#{rules.first.id}']"
    assert_selector first

    result = page.evaluate_async_script(<<~JS, first)
      const [sourceSelector] = arguments;
      const done = arguments[arguments.length - 1];
      const source = document.querySelector(sourceSelector);
      let main = document.scrollingElement;
      for (let node = source.parentElement; node; node = node.parentElement) {
        if (/auto|scroll/.test(getComputedStyle(node).overflowY) && node.scrollHeight > node.clientHeight) { main = node; break; }
      }
      const box = main.getBoundingClientRect();
      const y = Math.min(box.bottom, window.innerHeight) - 8;
      const x = box.left + box.width / 2;
      const dataTransfer = new DataTransfer();
      const fire = (element, type) => element.dispatchEvent(new DragEvent(type,
        { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      const marked = () => document.querySelector("[data-sortable-list-target='item'].border-primary");

      fire(source, "dragstart");
      // On the list itself (its dragover handler) and so the page's too.
      fire(source.closest("[data-controller~='sortable-list']"), "dragover");
      const first = marked();
      // No further pointer events: only the scrolling moves the rows.
      setTimeout(() => {
        const now = marked();
        // The slot a fresh pointer event would show at the same point (the
        // first row whose centre is below it, which may sit half a row lower).
        const list = source.closest("[data-controller~='sortable-list']");
        const expected = window.Stimulus.getControllerForElementAndIdentifier(list, "sortable-list").dropSlot(x, y)?.element;
        fire(source, "dragend");
        done({
          firstId: first?.dataset.sortableListId, nowId: now?.dataset.sortableListId,
          expectedId: expected?.dataset.sortableListId
        });
      }, 600);
    JS

    assert result["firstId"], "the first dragover showed no drop position: #{result.inspect}"
    assert_not_equal result["firstId"], result["nowId"], "the drop position stayed on a row that scrolled away"
    assert result["nowId"], "scrolling removed the drop position: #{result.inspect}"
    assert_equal result["expectedId"], result["nowId"], "the drop position is not where the pointer now is: #{result.inspect}"
  end

  # Pinch zoom or an on-screen keyboard can leave less on screen than the
  # layout viewport; the edges are those of what is visible.
  test "the edges are those of the visible part of the page" do
    sign_in @user
    assert_selector "[data-testid=home-cards]"

    result = page.evaluate_async_script(<<~JS)
      const done = arguments[arguments.length - 1];
      import("utils/drag_autoscroll").then(({ default: DragAutoscroll }) => {
        const box = document.createElement("div");
        box.style.cssText = "position: fixed; inset: 0; overflow-y: auto";
        box.innerHTML = '<div style="height: 50000px"><span>item</span></div>';
        document.body.append(box);
        box.scrollTop = 20000;
        const start = box.scrollTop;
        // Only the top 300px are on screen (as with a keyboard up).
        Object.defineProperty(window, "visualViewport", { configurable: true,
          value: { offsetTop: 0, offsetLeft: 0, height: 300, width: window.innerWidth } });
        const autoscroll = new DragAutoscroll();
        autoscroll.update(box.querySelector("span"), 100, 292);
        setTimeout(() => {
          const scrolled = box.scrollTop - start;
          autoscroll.stop();
          delete window.visualViewport;
          box.remove();
          done({ scrolled, innerHeight: window.innerHeight });
        }, 200);
      });
    JS

    assert_operator result["innerHeight"], :>, 400, "the layout viewport is too short for this check"
    assert_operator result["scrolled"], :>, 0, "a pointer at the visible bottom edge did not scroll: #{result.inspect}"
  end

  test "a rule dragged to the top edge scrolls the list up" do
    first = visit_long_rules_list

    result = page.evaluate_async_script(<<~JS, first)
      const [sourceSelector] = arguments;
      const done = arguments[arguments.length - 1];
      #{SCROLLER_OF}
      const source = document.querySelector(sourceSelector);
      const main = scrollerOf(source);
      main.scrollTop = main.scrollHeight;
      const box = main.getBoundingClientRect();
      const top = Math.max(box.top, 0) + 8;
      const x = box.left + box.width / 2;
      const dataTransfer = new DataTransfer();
      const fire = (element, type, y) => element.dispatchEvent(new DragEvent(type,
        { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      const start = main.scrollTop;
      // Picked up from the bottom of what is on screen, then held at the top.
      const visible = Array.from(document.querySelectorAll("[data-sortable-list-id^='rule:']"))
        .filter((row) => { const r = row.getBoundingClientRect(); return r.top > box.top && r.bottom < Math.min(box.bottom, window.innerHeight); });
      const dragged = visible[visible.length - 1];
      fire(dragged, "dragstart", top);
      const timer = setInterval(() => fire(document.elementFromPoint(x, top) || main, "dragover", top), 50);
      setTimeout(() => {
        clearInterval(timer);
        const scrolled = main.scrollTop - start;
        fire(dragged, "dragend", top);
        done({ scrolled, start });
      }, 800);
    JS

    assert_operator result["start"], :>, 200, "the list did not start scrolled down: #{result.inspect}"
    assert_operator result["scrolled"], :<, -100, "holding at the top edge did not scroll the list up: #{result.inspect}"
  end

  # Releasing a mouse drag with the pointer still in the edge zone sends no
  # further dragover; the scrolling must stop with the drag.
  test "a mouse drag released at the edge stops scrolling" do
    first = visit_long_rules_list

    result = page.evaluate_async_script(<<~JS, first)
      const [sourceSelector] = arguments;
      const done = arguments[arguments.length - 1];
      #{SCROLLER_OF}
      const source = document.querySelector(sourceSelector);
      const main = scrollerOf(source);
      const box = main.getBoundingClientRect();
      const y = Math.min(box.bottom, window.innerHeight) - 8;
      const x = box.left + box.width / 2;
      const dataTransfer = new DataTransfer();
      const fire = (element, type) => element.dispatchEvent(new DragEvent(type,
        { bubbles: true, cancelable: true, dataTransfer, clientX: x, clientY: y }));
      const start = main.scrollTop;
      fire(source, "dragstart");
      fire(document.elementFromPoint(x, y) || main, "dragover");
      setTimeout(() => {
        fire(source, "dragend");
        const released = main.scrollTop;
        setTimeout(() => done({ scrolled: released - start, afterRelease: main.scrollTop - released }), 400);
      }, 400);
    JS

    assert_operator result["scrolled"], :>, 50, "the drag did not scroll before the release: #{result.inspect}"
    assert_operator result["afterRelease"].abs, :<=, 20, "the list kept scrolling after the drag was released: #{result.inspect}"
  end

  private
    # Rules page with 30 rules; returns the selector of the first new rule.
    def visit_long_rules_list
      rules = 30.times.map do |index|
        @user.family.rules.create!(name: "Rule #{format('%02d', index)}", resource_type: "transaction",
          actions: [ Rule::Action.new(action_type: "exclude_transaction") ])
      end
      sign_in @user
      visit rules_path
      selector = "[data-sortable-list-id='rule:#{rules.first.id}']"
      assert_selector selector
      selector
    end

    # JS defining `scrollerOf(element)`: the box that scrolls it.
    SCROLLER_OF = <<~JS.freeze
      const scrollerOf = (element) => {
        for (let node = element.parentElement; node; node = node.parentElement) {
          if (/auto|scroll/.test(getComputedStyle(node).overflowY) && node.scrollHeight > node.clientHeight) return node;
        }
        return document.scrollingElement;
      };
    JS
end
