require "application_system_test_case"

class PrototypeMidReplySteerTest < ApplicationSystemTestCase
  test "desktop queued-strip steers mid-reply without duplicating messages" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "prototype" do
      page.driver.browser.manage.window.resize_to(1440, 900)

      visit prototype_mid_reply_steer_path(pace: 0.25)

      assert_selector "[data-testid='home-cards']"
      assert_selector "[data-testid='chat-messages']", count: 1
      assert_selector "[data-testid='chat-composer']", count: 1

      within "#chat-container" do
        assert_text "Categorize my 411 uncategorized transactions"
        assert_selector "[data-testid='assistant-reply-words']",
          text: "Found 411 uncategorized transactions. Starting with the largest merchants first."
        assert_selector "[data-testid='assistant-status']", text: "Creating a rule for Rappi"
        assert_no_selector "[data-testid='steer-queue']"

        find("[data-testid='chat-composer-input']").fill_in with: "Skip transfers and only do March"
        find("[data-testid='chat-composer-submit']").click

        assert_equal "", find("[data-testid='chat-composer-input']").value
        assert_selector "[data-testid='steer-queue']", text: "Skip transfers and only do March", wait: 5

        assert_selector "[data-testid='assistant-status'][data-steer-phase='taken']",
          text: "Looking at March uncategorized transactions", wait: 10
        assert_no_selector "[data-testid='steer-queue']"

        assert_selector "[data-testid='assistant-reply-words'][data-steer-phase='complete']",
          text: "Skipped transfers and categorized 28 March transactions across 6 merchants.", wait: 10
        assert_no_selector "[data-testid='assistant-status']"

        messages_text = find("[data-testid='chat-messages']").text
        assert_equal 1, messages_text.scan("Skip transfers and only do March").length
      end
    end
  end

  test "phone queued-strip renders full-screen chat cleanly above bottom nav" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "prototype" do
      page.driver.browser.manage.window.resize_to(390, 844)

      visit prototype_mid_reply_steer_path(pace: 0.25)

      assert_selector "[data-testid='chat-messages']", count: 1
      assert_selector "[data-testid='chat-composer']", count: 1

      rects = page.evaluate_script(<<~JS)
        (() => ({
          composerBottom: document.querySelector("[data-testid='chat-composer']").getBoundingClientRect().bottom,
          navTop: document.querySelector("nav[data-viewport-target='bottomNav']").getBoundingClientRect().top
        }))()
      JS
      assert_operator rects["composerBottom"], :<=, rects["navTop"],
        "expected composer to sit above bottom nav: #{rects.inspect}"

      find("[data-testid='chat-composer-input']").fill_in with: "Skip transfers and only do March"
      find("[data-testid='chat-composer-submit']").click

      assert_selector "[data-testid='steer-queue']", text: "Skip transfers and only do March", wait: 5
      assert_selector "[data-testid='assistant-status'][data-steer-phase='taken']",
        text: "Looking at March uncategorized transactions", wait: 10
      assert_selector "[data-testid='assistant-reply-words'][data-steer-phase='complete']",
        text: "Skipped transfers and categorized 28 March transactions across 6 merchants.", wait: 10
      assert_no_selector "[data-testid='assistant-status']"
    end
  end

  test "in-thread direction shows waiting caption then transitions cleanly without duplicate" do
    with_env_overrides OPENAI_ACCESS_TOKEN: "prototype" do
      page.driver.browser.manage.window.resize_to(1440, 900)

      visit prototype_mid_reply_steer_path(direction: "in-thread", pace: 0.25)

      within "#chat-container" do
        find("[data-testid='chat-composer-input']").fill_in with: "Skip transfers and only do March"
        find("[data-testid='chat-composer-submit']").click

        assert_no_selector "[data-testid='steer-queue']"
        assert_selector "[data-testid='steer-waiting-caption']", text: "Waiting for next step", wait: 5
        assert_selector "[data-testid='chat-messages']", text: "Skip transfers and only do March"

        assert_selector "[data-testid='assistant-status'][data-steer-phase='taken']",
          text: "Looking at March uncategorized transactions", wait: 10
        assert_no_selector "[data-testid='steer-waiting-caption']"

        assert_selector "[data-testid='assistant-reply-words'][data-steer-phase='complete']",
          text: "Skipped transfers and categorized 28 March transactions across 6 merchants.", wait: 10
        assert_no_selector "[data-testid='assistant-status']"

        messages_text = find("[data-testid='chat-messages']").text
        assert_equal 1, messages_text.scan("Skip transfers and only do March").length
      end
    end
  end
end
