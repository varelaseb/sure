require "application_system_test_case"

class PrototypeChatBackTest < ApplicationSystemTestCase
  test "phone chevron direction advances history into chat and pops cleanly back to threads list then Home" do
    page.driver.browser.manage.window.resize_to(390, 844)

    # Start on prototype threads list so the prototype user session is active, then establish Home -> threads list -> chat.
    visit prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']"

    visit root_path
    assert_current_path root_path

    page.execute_script("Turbo.visit(#{prototype_chat_back_path.to_json})")
    assert_current_path prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']", count: 1
    assert_selector "nav[data-viewport-target='bottomNav'] a[aria-current='page']", text: "Assistant"

    history_before = page.evaluate_script("window.history.length")

    first("[data-testid='chat-thread-link']").click

    assert_selector "[data-testid='chat-conversation']", count: 1
    assert_match %r{\A/prototype/chat-back/chats/[^?]+\z}, page.current_path
    assert_operator page.evaluate_script("window.history.length"), :>, history_before

    back_button = find("#chat-nav-back")
    assert_equal "All chats", back_button["aria-label"]
    assert_selector "#chat-nav-back svg path[d='m15 18-6-6 6-6']"
    assert_no_selector "#chat-nav-back svg path[d='M4 5h16']"

    box = back_button.evaluate_script("this.getBoundingClientRect().toJSON()")
    assert_operator box["width"], :>=, 44, "expected >= 44px touch target width on phone: #{box.inspect}"
    assert_operator box["height"], :>=, 44, "expected >= 44px touch target height on phone: #{box.inspect}"

    history_on_chat = page.evaluate_script("window.history.length")
    back_button.click

    assert_current_path prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']", count: 1
    assert_equal history_on_chat, page.evaluate_script("window.history.length"),
      "clicking #chat-nav-back should pop history instead of pushing a duplicate entry"

    page.go_back
    assert_current_path root_path
  end

  test "phone labeled-back direction shows Chats label, preserves direction, and pops back cleanly" do
    page.driver.browser.manage.window.resize_to(390, 844)

    visit prototype_chat_back_path(direction: "labeled-back")
    assert_selector "[data-testid='chat-threads-list']", count: 1

    first("[data-testid='chat-thread-link']").click

    assert_selector "[data-testid='chat-conversation']", count: 1
    assert_equal "labeled-back", Rack::Utils.parse_nested_query(URI(page.current_url).query)["direction"]

    back_button = find("#chat-nav-back", text: "Chats")
    assert_selector "#chat-nav-back svg path[d='m15 18-6-6 6-6']"
    assert_no_selector "#chat-nav-back svg path[d='M4 5h16']"

    box = back_button.evaluate_script("this.getBoundingClientRect().toJSON()")
    assert_operator box["height"], :>=, 44, "expected >= 44px touch target height on phone: #{box.inspect}"

    history_on_chat = page.evaluate_script("window.history.length")
    back_button.click

    assert_selector "[data-testid='chat-threads-list']", count: 1
    assert_equal prototype_chat_back_path, URI(page.current_url).path
    assert_equal "labeled-back", Rack::Utils.parse_nested_query(URI(page.current_url).query)["direction"]
    assert_equal history_on_chat, page.evaluate_script("window.history.length")
  end

  test "direct deep link to open chat falls back to navigating to threads list" do
    page.driver.browser.manage.window.resize_to(390, 844)

    user = Prototype::ChatBackScript.seed_user!
    chat = Prototype::ChatBackScript.ensure_threads!(user).first

    visit prototype_chat_back_chat_path(chat)
    assert_selector "[data-testid='chat-conversation']", count: 1

    find("#chat-nav-back").click

    assert_current_path prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']", count: 1
  end

  test "desktop viewport renders threads list and open chat cleanly with working back pop" do
    page.driver.browser.manage.window.resize_to(1440, 900)

    visit prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']", count: 1
    assert_no_selector "#chat-container"

    first("[data-testid='chat-thread-link']").click

    assert_selector "[data-testid='chat-conversation']", count: 1
    assert_selector "#chat-nav-back", count: 1
    assert_no_selector "#chat-container"

    find("#chat-nav-back").click

    assert_current_path prototype_chat_back_path
    assert_selector "[data-testid='chat-threads-list']", count: 1
  end
end
