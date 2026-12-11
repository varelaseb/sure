require "application_system_test_case"

# While the phone's on-screen keyboard is open the bar hides and nothing else
# moves; it shows again once the keyboard closes
# (docs/specs/navigation.spec.html#bar-keyboard). A headless browser has no
# on-screen keyboard, so these tests make the one change a phone's keyboard
# makes that the layout reads: the visual viewport shrinks by the keyboard's
# height under a layout viewport that keeps its own, and fires resize.
class PhoneKeyboardTest < ApplicationSystemTestCase
  BAR = "nav[data-viewport-target=bottomNav]".freeze
  COMPOSER = "#main #chat-form textarea".freeze
  KEYBOARD_HEIGHT = 336

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @user.chats.destroy_all
    sign_in @user
    page.driver.browser.manage.window.resize_to(390, 844)
  end

  test "pressing the composer opens the keyboard with the composer above it and no bar" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      visit chats_path
      assert_selector BAR
      before = layout

      find(COMPOSER).click
      open_keyboard

      assert_no_selector BAR
      assert_equal before, layout, "the page moved when the bar hid"
      assert page.evaluate_script(%(document.activeElement === document.querySelector("#{COMPOSER}")))
    end
  end

  test "closing the keyboard shows the bar with Home, Goals and Assistant again" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "test-token" do
      visit chats_path
      before = layout

      find(COMPOSER).click
      open_keyboard
      assert_no_selector BAR

      close_keyboard

      within(BAR) { assert_equal %w[Home Goals Assistant], all("a").map { |link| link.text.strip } }
      assert_equal before, layout, "the page moved when the bar came back"
    end
  end

  private
    def open_keyboard
      set_visual_viewport_height(%(document.documentElement.clientHeight - #{KEYBOARD_HEIGHT}))
    end

    # The visual viewport takes the height it reads without the override.
    def close_keyboard
      set_visual_viewport_height(nil)
    end

    def set_visual_viewport_height(height)
      page.execute_script(<<~JS)
        const viewport = window.visualViewport;
        #{height ? %(Object.defineProperty(viewport, "height", { configurable: true, get: () => #{height} });) : %(delete viewport.height;)}
        viewport.dispatchEvent(new Event("resize"));
      JS
    end

    # Where the page's parts sit: the top bar, the page's scrolling area and
    # the composer.
    def layout
      page.evaluate_script(<<~JS)
        ["nav[data-mobile-top-nav]", "#main", "#{COMPOSER}"].map((selector) => {
          const rect = document.querySelector(selector).getBoundingClientRect();
          return [selector, Math.round(rect.top), Math.round(rect.bottom)];
        })
      JS
    end
end
