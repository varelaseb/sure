require "application_system_test_case"

class PrototypeReplyStatusTest < ApplicationSystemTestCase
  test "desktop side panel plays live status through words and clears when done" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "prototype" do
      page.driver.browser.manage.window.resize_to(1440, 900)

      visit prototype_reply_status_path(pace: 0.04)

      assert_selector "[data-testid='home-cards']"

      within "#chat-container" do
        assert_text "Categorize all my uncategorized transactions"
        assert_selector "[data-testid='assistant-status']"
        assert_no_text "Not financial advice"

        assert_selector "[data-testid='assistant-reply-words']", text: "Previews look clean. Applying all seven.", wait: 10
        assert_selector "[data-testid='assistant-reply-words'][data-status-phase='complete']", text: "Done: created and applied 7 merchant rules", wait: 15
        assert_no_selector "[data-testid='assistant-status']"
      end
    end
  end

  test "phone page shows live status below words and steps direction stacks ended steps" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "prototype" do
      page.driver.browser.manage.window.resize_to(390, 844)

      visit prototype_reply_status_path(direction: "steps", pace: 0.05)

      assert_selector "[data-testid='assistant-status']", wait: 5
      assert_selector "[data-testid='assistant-status'] li", minimum: 2, wait: 10
      assert_selector "[data-testid='assistant-reply-words']", text: "Previews look clean. Applying all seven.", wait: 10
      assert_selector "[data-testid='assistant-reply-words'][data-status-phase='complete']", text: "247 one-off transactions", wait: 15
      assert_no_selector "[data-testid='assistant-status']"
    end
  end
end
